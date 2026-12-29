package com.ripple.server.db

import org.jetbrains.exposed.sql.SqlExpressionBuilder
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.insertIgnore
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update

/**
 * 开发演示数据:SEED_DEMO=true 时注入 2 个用户与 5 条已发布视频,
 * 便于立即验证 Feed/互动链路。生产环境严禁开启。
 */
object SeedRunner {

    fun runIfEnabled() {
        val hasUsers = transaction { Users.selectAll().limit(1).count() > 0 }
        if (hasUsers) return

        transaction {
            val now = System.currentTimeMillis()
            val alice = Users.insert {
                it[username] = "alice"
                it[nickname] = "Alice"
                it[bio] = "Demo creator"
                it[status] = "active"
                it[createdAt] = now
                it[updatedAt] = now
            }[Users.id]
            val bob = Users.insert {
                it[username] = "bob"
                it[nickname] = "Bob"
                it[bio] = "Just browsing"
                it[status] = "active"
                it[createdAt] = now
                it[updatedAt] = now
            }[Users.id]

            val titles = listOf(
                "Sunset over the city", "Morning coffee routine", "Street dance cover",
                "Cooking in 60 seconds", "Weekend hiking trip",
            )
            titles.forEachIndexed { i, title ->
                Videos.insert {
                    it[authorId] = if (i % 2 == 0) alice else bob
                    it[description] = title
                    it[status] = "published"
                    it[durationMs] = 15_000L + i * 3_000L
                    it[likeCount] = (100 - i * 10).toLong()
                    it[createdAt] = now - i * 3_600_000L
                    it[publishedAt] = now - i * 3_600_000L
                }
            }

            // alice 关注 bob,便于验证关注流(同步维护计数,保持数据一致)
            val insertedFollow = Follows.insertIgnore {
                it[followerId] = alice
                it[followeeId] = bob
                it[createdAt] = now
            }
            if (insertedFollow.insertedCount > 0) {
                Users.update({ Users.id eq bob }) {
                    with(SqlExpressionBuilder) { it[followerCount] = followerCount + 1L }
                }
                Users.update({ Users.id eq alice }) {
                    with(SqlExpressionBuilder) { it[followingCount] = followingCount + 1L }
                }
            }
        }
    }
}
