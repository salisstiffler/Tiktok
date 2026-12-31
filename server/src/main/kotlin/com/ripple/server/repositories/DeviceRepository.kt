package com.ripple.server.repositories

import com.ripple.server.db.Devices
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.deleteWhere
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update

data class DeviceRow(
    val id: Long,
    val userId: Long,
    val platform: String,
    val pushToken: String,
    val createdAt: Long,
    val updatedAt: Long,
)

fun ResultRow.toDeviceRow(): DeviceRow = DeviceRow(
    id = this[Devices.id],
    userId = this[Devices.userId],
    platform = this[Devices.platform],
    pushToken = this[Devices.pushToken],
    createdAt = this[Devices.createdAt],
    updatedAt = this[Devices.updatedAt],
)

/** 推送设备仓储(阶段 8b):注册/列表/删除。同一 user+platform+token 幂等(只刷新时间)。 */
class DeviceRepository {

    /** 注册或刷新设备令牌;返回 upsert 后的行。 */
    fun upsert(userId: Long, platform: String, pushToken: String): DeviceRow = transaction {
        val now = System.currentTimeMillis()
        val existing = Devices.selectAll().where {
            (Devices.userId eq userId) and
                (Devices.platform eq platform) and
                (Devices.pushToken eq pushToken)
        }.limit(1).firstOrNull()

        if (existing != null) {
            val id = existing[Devices.id]
            Devices.update({ Devices.id eq id }) {
                it[Devices.updatedAt] = now
            }
            existing.toDeviceRow().copy(updatedAt = now)
        } else {
            Devices.insert {
                it[Devices.userId] = userId
                it[Devices.platform] = platform
                it[Devices.pushToken] = pushToken
                it[Devices.createdAt] = now
                it[Devices.updatedAt] = now
            }
            Devices.selectAll().where {
                (Devices.userId eq userId) and
                    (Devices.platform eq platform) and
                    (Devices.pushToken eq pushToken)
            }.limit(1).first().toDeviceRow()
        }
    }

    fun listForUser(userId: Long): List<DeviceRow> = transaction {
        Devices.selectAll()
            .where { Devices.userId eq userId }
            .orderBy(Devices.updatedAt to SortOrder.DESC)
            .map { it.toDeviceRow() }
    }

    /** 删除自己的设备;返回是否删除了记录。 */
    fun delete(userId: Long, deviceId: Long): Boolean = transaction {
        val deleted = Devices.deleteWhere {
            org.jetbrains.exposed.sql.Op.build {
                (Devices.id eq deviceId) and (Devices.userId eq userId)
            }
        }
        deleted > 0
    }

    /** 推送分发用:取某用户全部有效令牌(按平台分组由调用方处理)。 */
    fun tokensForUser(userId: Long): List<Pair<String, String>> = transaction {
        Devices.selectAll()
            .where { Devices.userId eq userId }
            .map { it[Devices.platform] to it[Devices.pushToken] }
    }

    /** FCM 返回 UNREGISTERED 时清理失效令牌(阶段 8b)。 */
    fun deleteByToken(pushToken: String): Boolean = transaction {
        Devices.deleteWhere {
            org.jetbrains.exposed.sql.Op.build { Devices.pushToken eq pushToken }
        } > 0
    }
}