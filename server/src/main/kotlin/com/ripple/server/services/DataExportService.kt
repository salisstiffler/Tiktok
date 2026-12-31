package com.ripple.server.services

import com.ripple.server.db.Comments
import com.ripple.server.db.ConversationMembers
import com.ripple.server.db.Conversations
import com.ripple.server.db.Devices
import com.ripple.server.db.Favorites
import com.ripple.server.db.Follows
import com.ripple.server.db.Likes
import com.ripple.server.db.Lives
import com.ripple.server.db.Messages
import com.ripple.server.db.ModerationReports
import com.ripple.server.db.Notifications
import com.ripple.server.db.UserBlocks
import com.ripple.server.db.Users
import com.ripple.server.db.Videos
import com.ripple.server.domain.NotFoundException
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction

/**
 * 数据导出(阶段 7e):GDPR 式「个人信息可携带权」同步导出。
 * 汇总:资料、作品、评论、点赞/收藏、关注/拉黑、私信、通知、举报、直播、设备;
 * 隐私处理:仅含他人用户名(不含其资料),设备不含 push token 明文。
 * 每类列表限量 1000 条(私信 2000),超出仅计入 counts;生产可改异步任务 + 对象存储下载链接。
 */
class DataExportService {

    companion object {
        private const val LIMIT = 1000
        private const val MESSAGE_LIMIT = 2000
    }

    fun export(userId: Long): JsonObject = transaction {
        val user = Users.selectAll().where { Users.id eq userId }.limit(1).firstOrNull()
            ?: throw NotFoundException("user not found")

        // ---- 作品 / 评论 / 点赞 / 收藏 ----
        val videos = Videos.selectAll().where { Videos.authorId eq userId }
            .orderBy(Videos.createdAt to SortOrder.DESC).limit(LIMIT).toList()
        val comments = Comments.selectAll().where { Comments.userId eq userId }
            .orderBy(Comments.createdAt to SortOrder.DESC).limit(LIMIT).toList()
        val likes = Likes.selectAll().where { Likes.userId eq userId }
            .orderBy(Likes.createdAt to SortOrder.DESC).limit(LIMIT).toList()
        val favorites = Favorites.selectAll().where { Favorites.userId eq userId }
            .orderBy(Favorites.createdAt to SortOrder.DESC).limit(LIMIT).toList()

        // ---- 关注 / 粉丝 / 拉黑(仅带他人用户名)----
        val followingIds = Follows.selectAll().where { Follows.followerId eq userId }
            .orderBy(Follows.createdAt to SortOrder.DESC).limit(LIMIT).toList().map { it[Follows.followeeId] }
        val followerIds = Follows.selectAll().where { Follows.followeeId eq userId }
            .orderBy(Follows.createdAt to SortOrder.DESC).limit(LIMIT).toList().map { it[Follows.followerId] }
        val blockedIds = UserBlocks.selectAll().where { UserBlocks.blockerId eq userId }
            .orderBy(UserBlocks.createdAt to SortOrder.DESC).limit(LIMIT).toList().map { it[UserBlocks.blockedId] }
        val usernames = usernamesOf((followingIds + followerIds + blockedIds).distinct())

        // ---- 私信(我所在的会话 + 消息)----
        val convIds = ConversationMembers.selectAll().where { ConversationMembers.userId eq userId }
            .map { it[ConversationMembers.conversationId] }
        val conversations = if (convIds.isEmpty()) emptyList() else
            Conversations.selectAll().where { Conversations.id inList convIds }
                .orderBy(Conversations.createdAt to SortOrder.DESC).limit(LIMIT).toList()
        val messages = if (convIds.isEmpty()) emptyList() else
            Messages.selectAll().where { Messages.conversationId inList convIds }
                .orderBy(Messages.createdAt to SortOrder.ASC).limit(MESSAGE_LIMIT).toList()

        // ---- 通知 / 举报 / 直播 / 设备 ----
        val notifications = Notifications.selectAll().where { Notifications.userId eq userId }
            .orderBy(Notifications.createdAt to SortOrder.DESC).limit(LIMIT).toList()
        val reports = ModerationReports.selectAll().where { ModerationReports.reporterId eq userId }
            .orderBy(ModerationReports.createdAt to SortOrder.DESC).limit(LIMIT).toList()
        val lives = Lives.selectAll().where { Lives.anchorId eq userId }
            .orderBy(Lives.startedAt to SortOrder.DESC).limit(LIMIT).toList()
        val devices = Devices.selectAll().where { Devices.userId eq userId }
            .orderBy(Devices.createdAt to SortOrder.DESC).limit(LIMIT).toList()

        val now = System.currentTimeMillis()
        buildJsonObject {
            put("version", 1)
            put("exportedAt", now)
            putJsonObject("profile") {
                put("id", user[Users.id].toString())
                put("username", user[Users.username])
                put("nickname", user[Users.nickname])
                put("bio", user[Users.bio])
                put("email", user[Users.email])
                put("phone", user[Users.phone])
                put("avatarUrl", user[Users.avatarUrl])
                put("status", user[Users.status])
                put("createdAt", user[Users.createdAt])
            }
            putJsonObject("counts") {
                put("videos", Videos.selectAll().where { Videos.authorId eq userId }.count())
                put("comments", Comments.selectAll().where { Comments.userId eq userId }.count())
                put("likes", Likes.selectAll().where { Likes.userId eq userId }.count())
                put("favorites", Favorites.selectAll().where { Favorites.userId eq userId }.count())
                put("following", user[Users.followingCount])
                put("followers", user[Users.followerCount])
                put("conversations", convIds.size.toLong())
                put("messages", messages.size.toLong())
                put("notifications", Notifications.selectAll().where { Notifications.userId eq userId }.count())
                put("reports", reports.size.toLong())
                put("lives", lives.size.toLong())
                put("devices", devices.size.toLong())
            }
            putJsonArray("videos") {
                videos.forEach { v ->
                    add(
                        buildJsonObject {
                            put("id", v[Videos.id].toString())
                            put("description", v[Videos.description])
                            put("status", v[Videos.status])
                            put("durationMs", v[Videos.durationMs])
                            put("likeCount", v[Videos.likeCount])
                            put("commentCount", v[Videos.commentCount])
                            put("createdAt", v[Videos.createdAt])
                            put("publishedAt", v[Videos.publishedAt])
                        },
                    )
                }
            }
            putJsonArray("comments") {
                comments.forEach { c ->
                    add(
                        buildJsonObject {
                            put("id", c[Comments.id].toString())
                            put("videoId", c[Comments.videoId].toString())
                            put("parentId", c[Comments.parentId]?.toString())
                            put("content", c[Comments.content])
                            put("createdAt", c[Comments.createdAt])
                        },
                    )
                }
            }
            putJsonArray("likes") {
                likes.forEach { l ->
                    add(
                        buildJsonObject {
                            put("targetType", l[Likes.targetType])
                            put("targetId", l[Likes.targetId].toString())
                            put("createdAt", l[Likes.createdAt])
                        },
                    )
                }
            }
            putJsonArray("favorites") {
                favorites.forEach { f ->
                    add(
                        buildJsonObject {
                            put("videoId", f[Favorites.videoId].toString())
                            put("createdAt", f[Favorites.createdAt])
                        },
                    )
                }
            }
            putJsonArray("following") { followingIds.forEach { add(JsonPrimitive(usernames[it] ?: "user$it")) } }
            putJsonArray("followers") { followerIds.forEach { add(JsonPrimitive(usernames[it] ?: "user$it")) } }
            putJsonArray("blocks") { blockedIds.forEach { add(JsonPrimitive(usernames[it] ?: "user$it")) } }
            putJsonArray("conversations") {
                conversations.forEach { c ->
                    add(
                        buildJsonObject {
                            put("id", c[Conversations.id].toString())
                            put("type", c[Conversations.type])
                            put("createdAt", c[Conversations.createdAt])
                        },
                    )
                }
            }
            putJsonArray("messages") {
                messages.forEach { m ->
                    add(
                        buildJsonObject {
                            put("id", m[Messages.id].toString())
                            put("conversationId", m[Messages.conversationId].toString())
                            put("senderId", m[Messages.senderId].toString())
                            put("contentType", m[Messages.contentType])
                            put("content", m[Messages.content])
                            put("createdAt", m[Messages.createdAt])
                        },
                    )
                }
            }
            putJsonArray("notifications") {
                notifications.forEach { n ->
                    add(
                        buildJsonObject {
                            put("id", n[Notifications.id].toString())
                            put("type", n[Notifications.type])
                            put("targetType", n[Notifications.targetType])
                            put("targetId", n[Notifications.targetId]?.toString())
                            put("content", n[Notifications.content])
                            put("read", n[Notifications.read])
                            put("createdAt", n[Notifications.createdAt])
                        },
                    )
                }
            }
            putJsonArray("reports") {
                reports.forEach { r ->
                    add(
                        buildJsonObject {
                            put("id", r[ModerationReports.id].toString())
                            put("targetType", r[ModerationReports.targetType])
                            put("targetId", r[ModerationReports.targetId].toString())
                            put("reason", r[ModerationReports.reason])
                            put("status", r[ModerationReports.status])
                            put("createdAt", r[ModerationReports.createdAt])
                        },
                    )
                }
            }
            putJsonArray("lives") {
                lives.forEach { l ->
                    add(
                        buildJsonObject {
                            put("id", l[Lives.id].toString())
                            put("title", l[Lives.title])
                            put("status", l[Lives.status])
                            put("startedAt", l[Lives.startedAt])
                            put("endedAt", l[Lives.endedAt])
                        },
                    )
                }
            }
            putJsonArray("devices") {
                devices.forEach { d ->
                    add(
                        buildJsonObject {
                            put("id", d[Devices.id].toString())
                            put("platform", d[Devices.platform])
                            put("createdAt", d[Devices.createdAt])
                        },
                    )
                }
            }
        }
    }

    /** 批量取用户名(避免 N+1);查不到的用 user{id} 占位。 */
    private fun usernamesOf(ids: List<Long>): Map<Long, String> {
        if (ids.isEmpty()) return emptyMap()
        return Users.selectAll().where { Users.id inList ids }
            .associate { it[Users.id] to it[Users.username] }
    }
}