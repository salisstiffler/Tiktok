package com.ripple.server.services

import com.ripple.server.domain.BadRequestException
import com.ripple.server.domain.ForbiddenException
import com.ripple.server.repositories.UserRepository
import java.security.MessageDigest

/**
 * 青少年模式(阶段 7f):
 * - 开启需设置 4 位数字 PIN(SHA-256 存储);关闭需校验 PIN;
 * - 开启后服务端限制:发送礼物、发送私信、开播(见各 Service 的 isTeenMode 校验点);
 * - 差异说明:内容分级筛选、单日时长上限与 22:00-6:00 宵禁需内容审核体系/客户端计时配合,
 *   本期未实装(见 roadmap 差异说明)。
 */
class TeenModeService(private val users: UserRepository) {

    /** 切换青少年模式;返回切换后的开关状态。 */
    fun toggle(userId: Long, action: String, pin: String): Boolean {
        require(pin.length == 4 && pin.all { it.isDigit() }) { "pin must be 4 digits" }
        val current = users.findById(userId) ?: throw ForbiddenException()
        return when (action) {
            "enable" -> {
                users.setTeenMode(userId, true, hashPin(pin))
                true
            }
            "disable" -> {
                val stored = current.teenModePinHash
                if (!current.teenMode) throw BadRequestException("teen mode is already off")
                if (stored == null || stored != hashPin(pin)) throw BadRequestException("wrong pin")
                users.setTeenMode(userId, false, null)
                false
            }
            else -> throw BadRequestException("action must be enable or disable")
        }
    }

    private fun hashPin(pin: String): String =
        MessageDigest.getInstance("SHA-256")
            .digest(pin.toByteArray())
            .joinToString("") { "%02x".format(it) }
}