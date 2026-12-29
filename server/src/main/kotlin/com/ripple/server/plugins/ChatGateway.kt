package com.ripple.server.plugins

import com.ripple.server.config.AppConfig
import com.ripple.server.domain.MessageDto
import io.ktor.server.websocket.DefaultWebSocketServerSession
import io.ktor.websocket.Frame
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.Json
import org.slf4j.LoggerFactory
import java.util.concurrent.ConcurrentHashMap

/**
 * 私信实时网关(阶段 5):维护 userId → WebSocket 会话 的内存路由表。
 * - 同一用户多端登录时全部推送(每个会话独立);
 * - 多实例部署时应改为 Redis Pub/Sub 广播(架构文档 §3.4,当前开发单实例即可);
 * - 断线重连由客户端处理,离线消息走 REST 拉取兜底(MessageService.listMessages)。
 */
class ChatGateway {
    private val log = LoggerFactory.getLogger(javaClass)
    private val sessions = ConcurrentHashMap<Long, MutableSet<DefaultWebSocketServerSession>>()
    private val mutex = Mutex()

    /** 用户是否在线(会话列表小红点/在线状态用)。 */
    fun isOnline(userId: Long): Boolean = sessions.containsKey(userId)

    suspend fun register(userId: Long, session: DefaultWebSocketServerSession) {
        mutex.withLock {
            sessions.getOrPut(userId) { mutableSetOf() }.add(session)
        }
        log.debug("chat: user {} online (sessions={})", userId, sessions[userId]?.size)
    }

    suspend fun unregister(userId: Long, session: DefaultWebSocketServerSession) {
        mutex.withLock {
            sessions[userId]?.remove(session)
            if (sessions[userId]?.isEmpty() == true) sessions.remove(userId)
        }
    }

    /** 推送一条消息给接收者的所有在线会话;失败(连接已断)静默忽略。 */
    suspend fun push(recipientId: Long, message: MessageDto) {
        val targets = sessions[recipientId]?.toList() ?: return
        // 手工拼事件信封:{"type":"message","data":{...}}(WsEvent 泛化序列化成本更低)
        val text = """{"type":"message","data":${chatJson.encodeToString(MessageDto.serializer(), message)}}"""
        targets.forEach { s ->
            runCatching { s.send(Frame.Text(text)) }
                .onFailure { log.debug("chat: drop dead session for user {}", recipientId) }
        }
    }

    /** 回显给发送者自己的所有在线会话(多端同步);客户端按消息 id 去重。 */
    suspend fun pushEcho(senderId: Long, message: MessageDto) = push(senderId, message)
}

val chatJson = Json { encodeDefaults = true; explicitNulls = false }