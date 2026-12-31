package com.ripple.server.repositories

import com.ripple.server.db.Follows
import com.ripple.server.db.RefreshTokens
import com.ripple.server.db.UserBlocks
import com.ripple.server.db.Users
import org.jetbrains.exposed.sql.Op
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SqlExpressionBuilder
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.deleteWhere
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.insertIgnore
import org.jetbrains.exposed.sql.lowerCase
import org.jetbrains.exposed.sql.or
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update

data class UserRow(
    val id: Long,
    val username: String,
    val phone: String?,
    val email: String?,
    val passwordHash: String?,
    val nickname: String,
    val avatarUrl: String?,
    val bio: String,
    val status: String,
    val followerCount: Long,
    val followingCount: Long,
    val createdAt: Long,
    /** 阶段 7f:青少年模式。 */
    val teenMode: Boolean = false,
    /** 阶段 7f:青少年模式 PIN 的 SHA-256 哈希(未开启时为 null)。 */
    val teenModePinHash: String? = null,
)

fun ResultRow.toUserRow(): UserRow = UserRow(
    id = this[Users.id],
    username = this[Users.username],
    phone = this[Users.phone],
    email = this[Users.email],
    passwordHash = this[Users.passwordHash],
    nickname = this[Users.nickname],
    avatarUrl = this[Users.avatarUrl],
    bio = this[Users.bio],
    status = this[Users.status],
    followerCount = this[Users.followerCount],
    followingCount = this[Users.followingCount],
    createdAt = this[Users.createdAt],
    teenMode = this[Users.teenMode],
    teenModePinHash = this[Users.teenModePin],
)

class UserRepository {

    fun findById(id: Long): UserRow? =
        transaction { Users.selectAll().where { Users.id eq id }.limit(1).firstOrNull()?.toUserRow() }

    fun findByEmail(email: String): UserRow? =
        transaction { Users.selectAll().where { Users.email eq email }.limit(1).firstOrNull()?.toUserRow() }

    fun findByPhone(phone: String): UserRow? =
        transaction { Users.selectAll().where { Users.phone eq phone }.limit(1).firstOrNull()?.toUserRow() }

    fun findByUsername(username: String): UserRow? =
        transaction { Users.selectAll().where { Users.username eq username }.limit(1).firstOrNull()?.toUserRow() }

    fun create(
        username: String,
        nickname: String,
        email: String? = null,
        phone: String? = null,
        passwordHash: String? = null,
    ): Long {
        val now = System.currentTimeMillis()
        return transaction {
            Users.insert {
                it[Users.username] = username
                it[Users.nickname] = nickname
                it[Users.email] = email
                it[Users.phone] = phone
                it[Users.passwordHash] = passwordHash
                it[Users.bio] = ""
                it[Users.status] = "active"
                it[Users.createdAt] = now
                it[Users.updatedAt] = now
            }[Users.id]
        }
    }

    fun updateProfile(userId: Long, nickname: String?, bio: String?, avatarUrl: String?) {
        val now = System.currentTimeMillis()
        transaction {
            Users.update({ Users.id eq userId }) {
                if (nickname != null) it[Users.nickname] = nickname
                if (bio != null) it[Users.bio] = bio
                if (avatarUrl != null) it[Users.avatarUrl] = avatarUrl
                it[Users.updatedAt] = now
            }
        }
    }

    /** 封禁/解封:更新 status 与 ban_reason(解封时置空原因)。返回受影响行数。 */
    fun setStatus(userId: Long, status: String, banReason: String?): Int = transaction {
        Users.update({ Users.id eq userId }) {
            it[Users.status] = status
            it[Users.banReason] = banReason
            it[Users.updatedAt] = System.currentTimeMillis()
        }
    }

    /** 用户是否处于封禁状态(认证层每请求校验;规模化后可加 Redis 缓存)。 */
    fun isBanned(userId: Long): Boolean =
        transaction {
            Users.selectAll().where { Users.id eq userId }.limit(1)
                .firstOrNull()?.get(Users.status) == "banned"
        }

    /** 阶段 7f:青少年模式是否开启(礼物/私信/开播限制点校验)。 */
    fun isTeenMode(userId: Long): Boolean =
        transaction {
            Users.selectAll().where { Users.id eq userId }.limit(1)
                .firstOrNull()?.get(Users.teenMode) ?: false
        }

    /** 阶段 7f:开关青少年模式;enabled=true 时写入 PIN 哈希,关闭时清空。返回受影响行数。 */
    fun setTeenMode(userId: Long, enabled: Boolean, pinHash: String?): Int = transaction {
        Users.update({ Users.id eq userId }) {
            it[Users.teenMode] = enabled
            it[Users.teenModePin] = if (enabled) pinHash else null
            it[Users.updatedAt] = System.currentTimeMillis()
        }
    }

    /** 吊销某用户全部 refresh token(封禁时调用,阻止刷新续期)。 */
    fun revokeAllRefreshTokens(userId: Long): Int = transaction {
        RefreshTokens.update({ RefreshTokens.userId eq userId }) {
            it[RefreshTokens.revoked] = true
        }
    }

    fun isFollowing(followerId: Long, followeeId: Long): Boolean =
        transaction {
            Follows.selectAll().where { (Follows.followerId eq followerId) and (Follows.followeeId eq followeeId) }
                .limit(1).firstOrNull() != null
        }

    /** 幂等:重复关注不报错、不重复计数。 */
    fun follow(followerId: Long, followeeId: Long) = transaction {
        val inserted = Follows.insertIgnore {
            it[Follows.followerId] = followerId
            it[Follows.followeeId] = followeeId
            it[Follows.createdAt] = System.currentTimeMillis()
        }
        if (inserted.insertedCount > 0) {
            Users.update({ Users.id eq followerId }) {
                with(SqlExpressionBuilder) {
                    it[Users.followingCount] = Users.followingCount + 1L
                }
            }
            Users.update({ Users.id eq followeeId }) {
                with(SqlExpressionBuilder) {
                    it[Users.followerCount] = Users.followerCount + 1L
                }
            }
        }
    }

    fun unfollow(followerId: Long, followeeId: Long) = transaction {
        val deleted = Follows.deleteWhere {
            Op.build {
                (Follows.followerId eq followerId) and (Follows.followeeId eq followeeId)
            }
        }
        if (deleted > 0) {
            Users.update({ Users.id eq followerId }) {
                with(SqlExpressionBuilder) {
                    it[Users.followingCount] = Users.followingCount - 1L
                }
            }
            Users.update({ Users.id eq followeeId }) {
                with(SqlExpressionBuilder) {
                    it[Users.followerCount] = Users.followerCount - 1L
                }
            }
        }
        deleted
    }

    /** 用户搜索(阶段 4):username/nickname 模糊匹配,仅活跃账号。 */
    fun search(query: String, limit: Int): List<UserRow> = transaction {
        val like = "%${query.replace("%", "\\%").replace("_", "\\_")}%"
        Users.selectAll().where {
            (((Users.username.lowerCase() like like) or (Users.nickname.lowerCase() like like))
                and (Users.status eq "active"))
        }.limit(limit).map { it.toUserRow() }
    }

    fun listFollowers(userId: Long, limit: Int): List<UserRow> = transaction {
        Follows.selectAll().where { Follows.followeeId eq userId }
            .orderBy(Follows.createdAt to org.jetbrains.exposed.sql.SortOrder.DESC)
            .limit(limit)
            .map { it[Follows.followerId] }
            .mapNotNull { id -> Users.selectAll().where { Users.id eq id }.limit(1).firstOrNull()?.toUserRow() }
    }

    fun listFollowing(userId: Long, limit: Int): List<UserRow> = transaction {
        Follows.selectAll().where { Follows.followerId eq userId }
            .orderBy(Follows.createdAt to org.jetbrains.exposed.sql.SortOrder.DESC)
            .limit(limit)
            .map { it[Follows.followeeId] }
            .mapNotNull { id -> Users.selectAll().where { Users.id eq id }.limit(1).firstOrNull()?.toUserRow() }
    }

    // ---------- 阶段 7b:拉黑 ----------

    /** 幂等:a 拉黑 b(重复拉黑不报错)。 */
    fun block(bid: Long, targetId: Long) = transaction {
        val inserted = UserBlocks.insertIgnore {
            it[UserBlocks.blockerId] = bid
            it[UserBlocks.blockedId] = targetId
            it[UserBlocks.createdAt] = System.currentTimeMillis()
        }
        inserted.insertedCount > 0
    }

    fun unblock(bid: Long, targetId: Long) = transaction {
        UserBlocks.deleteWhere {
            Op.build {
                (UserBlocks.blockerId eq bid) and (UserBlocks.blockedId eq targetId)
            }
        }
    }

    /** a 与 b 之间是否存在任一方向的拉黑(用于内容/私信拦截)。 */
    fun isBlockedBetween(a: Long, b: Long): Boolean = transaction {
        UserBlocks.selectAll().where {
            Op.build {
                ((UserBlocks.blockerId eq a) and (UserBlocks.blockedId eq b)) or
                    ((UserBlocks.blockerId eq b) and (UserBlocks.blockedId eq a))
            }
        }.limit(1).firstOrNull() != null
    }

    /** a 需要屏蔽的用户 id 集合(含 a 拉黑的 + 拉黑了 a 的;feed/搜索过滤用)。 */
    fun blockedUserIdSet(a: Long): Set<Long> = transaction {
        val byMe = UserBlocks.selectAll()
            .where { UserBlocks.blockerId eq a }
            .map { it[UserBlocks.blockedId] }.toSet()
        val byThem = UserBlocks.selectAll()
            .where { UserBlocks.blockedId eq a }
            .map { it[UserBlocks.blockerId] }.toSet()
        byMe + byThem
    }

    /** blockerId 是否拉黑了 blockedId(单方向,阶段 7c)。 */
    fun isBlockedBy(blockerId: Long, blockedId: Long): Boolean = transaction {
        UserBlocks.selectAll().where {
            Op.build { (UserBlocks.blockerId eq blockerId) and (UserBlocks.blockedId eq blockedId) }
        }.limit(1).firstOrNull() != null
    }

    /** 我拉黑的用户列表(按拉黑时间倒序)。 */
    fun listBlocked(bid: Long, limit: Int): List<UserRow> = transaction {
        UserBlocks.selectAll()
            .where { UserBlocks.blockerId eq bid }
            .orderBy(UserBlocks.createdAt to org.jetbrains.exposed.sql.SortOrder.DESC)
            .limit(limit)
            .map { it[UserBlocks.blockedId] }
            .mapNotNull { id -> Users.selectAll().where { Users.id eq id }.limit(1).firstOrNull()?.toUserRow() }
    }

    /** 拉了我的用户列表(阶段 7c;按拉黑时间倒序)。 */
    fun listBlockedMe(bid: Long, limit: Int): List<UserRow> = transaction {
        UserBlocks.selectAll()
            .where { UserBlocks.blockedId eq bid }
            .orderBy(UserBlocks.createdAt to org.jetbrains.exposed.sql.SortOrder.DESC)
            .limit(limit)
            .map { it[UserBlocks.blockerId] }
            .mapNotNull { id -> Users.selectAll().where { Users.id eq id }.limit(1).firstOrNull()?.toUserRow() }
    }
}