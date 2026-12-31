package com.ripple.server.services

import com.ripple.server.config.AppConfig
import com.ripple.server.repositories.DeviceRepository
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.slf4j.LoggerFactory
import java.net.URI
import java.net.URLEncoder
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.security.KeyFactory
import java.security.Signature
import java.security.spec.PKCS8EncodedKeySpec
import java.time.Duration
import java.util.Base64
import java.util.concurrent.atomic.AtomicReference

/**
 * FCM HTTP v1 推送分发器(阶段 8b)。
 *
 * 凭证:服务账号 JSON(内联或文件路径,FCM_CREDENTIALS),需 project 级
 * Firebase 发送权限;流程:
 * 1. 用服务账号私钥签 RS256 JWT(grant_type=jwt-bearer)换 OAuth2 access_token(缓存至过期前 60s);
 * 2. `POST {FCM_API_BASE}/v1/projects/{projectId}/messages:send` 携带 Bearer token 逐设备发送;
 * 3. 失败仅记日志(通知落库已成功,不影响主流程);设备令牌已注销(UNREGISTERED)时删除设备行。
 *
 * 仅支持 android/ios 令牌(web 推送需 VAPID,另行规划);不引入 google-cloud 依赖,
 * 用 JDK HttpClient + 标准库签名实现,便于离线构建。
 */
class FcmPushDispatcher(
    private val config: AppConfig,
    private val devices: DeviceRepository,
) : PushDispatcher {
    private val log = LoggerFactory.getLogger(javaClass)
    private val json = Json
    private val http: HttpClient = HttpClient.newBuilder()
        .connectTimeout(Duration.ofSeconds(10))
        .build()

    private val clientEmail: String
    private val privateKey: java.security.PrivateKey

    /** 缓存的 access token(value = Pair(token, expiresAtEpochSec))。 */
    private val tokenCache = AtomicReference<Pair<String, Long>?>()

    init {
        val raw = loadCredentials()
        val obj = json.parseToJsonElement(raw).jsonObject
        clientEmail = obj["client_email"]?.jsonPrimitive?.content
            ?: throw IllegalArgumentException("FCM credentials missing client_email")
        val pem = obj["private_key"]?.jsonPrimitive?.content
            ?: throw IllegalArgumentException("FCM credentials missing private_key")
        privateKey = parsePkcs8(pem)
        log.info("FCM push enabled: project={} client={}", config.fcmProjectId, clientEmail)
    }

    private fun loadCredentials(): String {
        val v = config.fcmCredentials.trim()
        if (v.startsWith("{")) return v // 内联 JSON
        return java.io.File(v).readText(Charsets.UTF_8) // 文件路径
    }

    private fun parsePkcs8(pem: String): java.security.PrivateKey {
        val der = Base64.getMimeDecoder().decode(
            pem.lines().filter { !it.startsWith("-----") }.joinToString(""),
        )
        return KeyFactory.getInstance("RSA").generatePrivate(PKCS8EncodedKeySpec(der))
    }

    override fun dispatch(userId: Long, title: String, body: String) {
        val targets = devices.tokensForUser(userId).filter { it.first in setOf("android", "ios") }
        if (targets.isEmpty()) return
        val token = accessToken()
        targets.forEach { (_, pushToken) ->
            runCatching { sendMessage(token, pushToken, title, body) }
                .onFailure { e ->
                    log.warn("fcm send failed user=$userId token=***: {}", e.message)
                    if ((e.message ?: "").contains("UNREGISTERED", ignoreCase = true)) {
                        devices.deleteByToken(pushToken) // 令牌已失效,清理设备行
                    }
                }
        }
    }

    /** OAuth2 access token(服务账号 JWT 换取,缓存复用)。 */
    private fun accessToken(): String {
        tokenCache.get()?.let { (t, exp) -> if (System.currentTimeMillis() / 1000 < exp - 60) return t }
        val now = System.currentTimeMillis() / 1000
        val assertion = buildAssertion(now)
        val form = "grant_type=${URLEncoder.encode("urn:ietf:params:oauth:grant-type:jwt-bearer", "UTF-8")}" +
            "&assertion=${URLEncoder.encode(assertion, "UTF-8")}"
        val resp = http.send(
            HttpRequest.newBuilder(URI.create(config.fcmTokenUri))
                .header("Content-Type", "application/x-www-form-urlencoded")
                .POST(HttpRequest.BodyPublishers.ofString(form))
                .build(),
            HttpResponse.BodyHandlers.ofString(),
        )
        if (resp.statusCode() !in 200..299) {
            throw IllegalStateException("fcm token endpoint ${resp.statusCode()}: ${resp.body().take(200)}")
        }
        val obj = json.parseToJsonElement(resp.body()).jsonObject
        val at = obj["access_token"]?.jsonPrimitive?.content ?: throw IllegalStateException("no access_token")
        val expiresIn = obj["expires_in"]?.jsonPrimitive?.content?.toLongOrNull() ?: 3600L
        tokenCache.set(at to now + expiresIn)
        return at
    }

    /** RS256 JWT 断言(iss/scope/aud/exp/iat),仅标准库签名。 */
    private fun buildAssertion(nowSec: Long): String {
        fun b64url(s: String) = Base64.getUrlEncoder().withoutPadding().encodeToString(s.toByteArray())
        val header = b64url("""{"alg":"RS256","typ":"JWT"}""")
        val claims = b64url(
            """{"iss":"$clientEmail","scope":"https://www.googleapis.com/auth/firebase.messaging",""" +
                """"aud":"${config.fcmTokenUri}","exp":${nowSec + 3600},"iat":$nowSec}""",
        )
        val signingInput = "$header.$claims"
        val sig = Signature.getInstance("SHA256withRSA").run {
            initSign(privateKey)
            update(signingInput.toByteArray())
            sign()
        }
        return "$signingInput.${Base64.getUrlEncoder().withoutPadding().encodeToString(sig)}"
    }

    private fun sendMessage(accessToken: String, pushToken: String, title: String, body: String) {
        val payload = """{"message":{"token":${jsonString(pushToken)},"notification":""" +
            """{"title":${jsonString(title)},"body":${jsonString(body)}},""" +
            """"android":{"priority":"high"},"apns":{"headers":{"apns-priority":"10"}}}}"""
        val url = "${config.fcmApiBase}/v1/projects/${config.fcmProjectId}/messages:send"
        val resp = http.send(
            HttpRequest.newBuilder(URI.create(url))
                .header("Authorization", "Bearer $accessToken")
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(payload))
                .build(),
            HttpResponse.BodyHandlers.ofString(),
        )
        if (resp.statusCode() !in 200..299) {
            throw IllegalStateException("fcm send ${resp.statusCode()}: ${resp.body().take(300)}")
        }
    }

    /** JSON 字符串字面量转义(标题/正文可含引号、换行、emoji)。 */
    private fun jsonString(s: String): String {
        val sb = StringBuilder("\"")
        for (c in s) {
            when (c) {
                '"' -> sb.append("\\\"")
                '\\' -> sb.append("\\\\")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                else -> if (c < ' ') sb.append("\\u%04x".format(c.code)) else sb.append(c)
            }
        }
        return sb.append('"').toString()
    }
}