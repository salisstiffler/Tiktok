package com.ripple.server.plugins

import com.ripple.server.domain.LiveChatMessage
import com.ripple.server.repositories.LiveMessageRepository
import io.ktor.server.websocket.DefaultWebSocketServerSession
import io.ktor.websocket.Frame
import io.ktor.websocket.close
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.builtins.ListSerializer
import org.slf4j.LoggerFactory
import java.util.concurrent.ConcurrentHashMap

/**
 * 直播弹幕网关(阶段 6b;阶段 6d 持久化):liveId → WebSocket 会话 的内存路由表。
 * - 与 [ChatGateway](私信)同模式;多实例部署时应改为 Redis Pub/Sub 广播(架构文档 §3.4);
 * - 弹幕经 [LiveMessageRepository] 落库(阶段 6d):broadcast 先写库取数据库 id 回填,
 *   再发给房间全部在线会话;历史回放(connected 帧 / REST)统一读库,重启不丢;
 * - 下播时 [closeRoom] 广播 live-ended 帧并断开该房间全部连接(弹幕保留在库中供回放)。
 */
class LiveChatGateway(private val messages: LiveMessageRepository) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val sessions = ConcurrentHashMap<Long, MutableSet<DefaultWebSocketServerSession>>()
    private val mutex = Mutex()

    suspend fun register(liveId: Long, session: DefaultWebSocketServerSession) {
        mutex.withLock {
            sessions.getOrPut(liveId) { mutableSetOf() }.add(session)
        }
        log.debug("live-chat: live {} sessions={}", liveId, sessions[liveId]?.size)
    }

    suspend fun unregister(liveId: Long, session: DefaultWebSocketServerSession) {
        mutex.withLock {
            sessions[liveId]?.remove(session)
            if (sessions[liveId]?.isEmpty() == true) sessions.remove(liveId)
        }
    }

    /**
     * 广播一条弹幕(阶段 6d:先落库,数据库 id 回填后再广播)。
     * 返回持久化后的消息(id 为数据库生成值),调用方应以返回值为准。
     */
    suspend fun broadcast(liveId: Long, message: LiveChatMessage): LiveChatMessage {
        val persisted = messages.insert(liveId, message).let { message.copy(id = it.toString()) }
        val text = """{"type":"chat","data":${chatJson.encodeToString(LiveChatMessage.serializer(), persisted)}}"""
        val targets = sessions[liveId]?.toList() ?: return persisted
        targets.forEach { s ->
            runCatching { s.send(Frame.Text(text)) }
                .onFailure { log.debug("live-chat: drop dead session in live {}", liveId) }
        }
        return persisted
    }

    /** 最近弹幕(新连接历史 / REST 兜底),读库,按时间正序(阶段 6d)。 */
    fun historyOf(liveId: Long, limit: Int = HISTORY_CAP): List<LiveChatMessage> =
        messages.listRecent(liveId, limit)

    /** 整段历史 JSON(connected 帧内嵌用)。 */
    fun historyJson(liveId: Long, limit: Int = HISTORY_CAP): String =
        chatJson.encodeToString(ListSerializer(LiveChatMessage.serializer()), historyOf(liveId, limit))

    /** 下播:通知房间全部连接 live-ended 并清空会话(弹幕保留在库中供历史回放)。 */
    suspend fun closeRoom(liveId: Long) {
        val targets = sessions.remove(liveId)?.toList() ?: emptyList()
        targets.forEach { s ->
            runCatching { s.send(Frame.Text("""{"type":"live-ended"}""")) }
            runCatching { s.close() }
        }
    }

    companion object {
        const val HISTORY_CAP = 50
    }
}