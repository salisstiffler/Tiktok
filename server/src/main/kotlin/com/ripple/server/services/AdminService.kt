package com.ripple.server.services

import com.ripple.server.domain.ConflictException
import com.ripple.server.domain.NotFoundException
import com.ripple.server.repositories.UserRepository

/**
 *  Moderation(阶段 7d):账号封禁/解封。
 * 封禁 = status 置 banned + 记录原因 + 吊销全部 refresh token(阻止续期);
 * 已签发的 access token 由认证层每请求查封禁状态即时拦截,无需等过期。
 */
class AdminService(private val users: UserRepository) {

    fun ban(userId: Long, reason: String): Map<String, String> {
        val user = users.findById(userId) ?: throw NotFoundException("user not found")
        if (user.status == "deleted") throw ConflictException("user deleted")
        users.setStatus(userId, "banned", reason.ifBlank { null })
        users.revokeAllRefreshTokens(userId)
        return mapOf("userId" to userId.toString(), "status" to "banned")
    }

    fun unban(userId: Long): Map<String, String> {
        val user = users.findById(userId) ?: throw NotFoundException("user not found")
        if (user.status != "banned") throw ConflictException("user not banned")
        users.setStatus(userId, "active", null)
        return mapOf("userId" to userId.toString(), "status" to "active")
    }
}