package com.ripple.server.services

import at.favre.lib.crypto.bcrypt.BCrypt
import com.auth0.jwt.JWT
import com.auth0.jwt.algorithms.Algorithm
import com.auth0.jwt.interfaces.DecodedJWT
import com.ripple.server.config.AppConfig
import com.ripple.server.domain.*
import com.ripple.server.db.RefreshTokens
import com.ripple.server.repositories.UserRepository
import com.ripple.server.repositories.UserRow
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update
import java.util.Date
import java.util.UUID

/**
 * 认证服务:注册/登录/验证码登录/JWT 签发与轮换/登出吊销。
 * TODO(阶段1加固): 密码哈希升级为 argon2id;验证码接入短信服务商;refresh 并发竞态处理。
 */
class AuthService(
    private val config: AppConfig,
    private val users: UserRepository,
) {
    private val algorithm: Algorithm = Algorithm.HMAC256(config.jwtSecret)
    private val verifier = JWT.require(algorithm).withIssuer(config.jwtIssuer).build()

    // 开发期万能验证码;生产必须接入短信服务并移除此逻辑
    private val devSmsCode = "000000"

    fun register(email: String, password: String): TokenPair {
        requireValidEmail(email)
        require(password.length in 8..72) { "password must be 8-72 characters" }
        if (users.findByEmail(email) != null) throw ConflictException("email already registered")

        val hash = BCrypt.withDefaults().hashToString(12, password.toCharArray())
        val username = generateUsername(email)
        val id = users.create(username = username, nickname = username, email = email, passwordHash = hash)
        return issueTokens(id)
    }

    fun login(identifier: String, password: String): TokenPair {
        val user = users.findByEmail(identifier)
            ?: users.findByPhone(identifier)
            ?: users.findByUsername(identifier)
            ?: throw UnauthorizedException("invalid credentials")
        if (user.status == "banned") throw AccountBanException()

        val hash = user.passwordHash
            ?: throw UnauthorizedException("this account uses passwordless login")
        val ok = BCrypt.verifyer().verify(password.toCharArray(), hash).verified
        if (!ok) throw UnauthorizedException("invalid credentials")
        return issueTokens(user.id)
    }

    fun smsLogin(phone: String, code: String): TokenPair {
        require(phone.matches(Regex("^\\+?\\d{6,15}$"))) { "invalid phone number" }
        if (code != devSmsCode) throw VerificationFailedException()

        val existing = users.findByPhone(phone)
        val id = existing?.id ?: users.create(
            username = "u${phone.takeLast(8)}_${UUID.randomUUID().toString().take(4)}",
            nickname = "用户${phone.takeLast(4)}",
            phone = phone,
        )
        if (existing?.status == "banned") throw AccountBanException()
        return issueTokens(id)
    }

    fun refresh(refreshToken: String): TokenPair {
        val claims = verifyToken(refreshToken)
        require(claims.getClaim("typ").asString() == "refresh") { "not a refresh token" }
        val jti = claims.id ?: throw UnauthorizedException("invalid refresh token")

        val stored = transaction {
            RefreshTokens.selectAll().where { RefreshTokens.jti eq jti }.limit(1).firstOrNull()
        } ?: throw UnauthorizedException("refresh token revoked")
        val revoked = stored[RefreshTokens.revoked]
        val expiresAt = stored[RefreshTokens.expiresAt]
        if (revoked || expiresAt < System.currentTimeMillis()) {
            throw UnauthorizedException("refresh token expired")
        }

        // 轮换:作废旧 token,签发新对
        transaction {
            RefreshTokens.update({ RefreshTokens.jti eq jti }) { it[RefreshTokens.revoked] = true }
        }
        val userId = stored[RefreshTokens.userId]
        // 封禁校验:被封用户的 refresh token 不能续期(封禁时已吊销存量 refresh token,此处双保险)
        if (users.findById(userId)?.status == "banned") throw AccountBanException()
        return issueTokens(userId)
    }

    fun logout(refreshToken: String) {
        val claims = verifyToken(refreshToken)
        val jti = claims.id ?: return
        transaction {
            RefreshTokens.update({ RefreshTokens.jti eq jti }) { it[RefreshTokens.revoked] = true }
        }
    }

    // ---------- 内部 ----------

    private fun issueTokens(userId: Long): TokenPair {
        val now = System.currentTimeMillis()
        val access = JWT.create()
            .withClaim("uid", userId.toString())
            .withClaim("typ", "access")
            .withIssuer(config.jwtIssuer)
            .withIssuedAt(Date(now))
            .withExpiresAt(Date(now + config.accessTtlSeconds * 1000))
            .sign(algorithm)

        val jti = UUID.randomUUID().toString()
        val refresh = JWT.create()
            .withClaim("uid", userId.toString())
            .withClaim("typ", "refresh")
            .withJWTId(jti)
            .withIssuer(config.jwtIssuer)
            .withIssuedAt(Date(now))
            .withExpiresAt(Date(now + config.refreshTtlSeconds * 1000))
            .sign(algorithm)

        transaction {
            RefreshTokens.insert {
                it[RefreshTokens.jti] = jti
                it[RefreshTokens.userId] = userId
                it[RefreshTokens.expiresAt] = now + config.refreshTtlSeconds * 1000
                it[RefreshTokens.revoked] = false
                it[RefreshTokens.createdAt] = now
            }
        }
        return TokenPair(accessToken = access, refreshToken = refresh, expiresIn = config.accessTtlSeconds)
    }

    private fun verifyToken(token: String): DecodedJWT =
        try {
            verifier.verify(token)
        } catch (e: Exception) {
            throw UnauthorizedException("invalid or expired token")
        }

    private fun requireValidEmail(email: String) {
        require(email.matches(Regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$"))) { "invalid email" }
    }

    private fun generateUsername(email: String): String {
        val base = email.substringBefore('@').lowercase().filter { it.isLetterOrDigit() }.take(20)
            .ifEmpty { "user" }
        var candidate = base
        var suffix = 0
        while (users.findByUsername(candidate) != null) {
            suffix++
            candidate = "$base$suffix"
        }
        return candidate
    }
}
