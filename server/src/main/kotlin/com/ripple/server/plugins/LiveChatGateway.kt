package com.ripple.server.plugins

import com.ripple.server.domain.LiveChatMessage
import io.ktor.server.websocket.DefaultWebSocketServerSession
import io.ktor.websocket.Frame
import io.ktor.websocket.close
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.builtins.ListSerializer
import org.slf4j.LoggerFactory
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/**
 * 直播弹幕网关(阶段 6b):liveId → WebSocket 会话 的内存路由表 + 每房间环形历史。
 * - 与 [ChatGateway](私信)同模式;多实例部署时应改为 Redis Pub/Sub 广播(架构文档 §3.4);
 * - 历史仅内存(每房间最近 50 条),新连接进入时随 connected 帧下发,断线重连不丢最近弹幕;
 * - 下播时 [closeRoom] 广播 live-ended 帧并断开该房间全部连接。
 */
class LiveChatGateway {
    private val log = LoggerFactory.getLogger(javaClass)
    private val sessions = ConcurrentHashMap<Long, MutableSet<DefaultWebSocketServerSession>>()
    private val mutex = Mutex()

    /** 每房间弹幕历史(环形,最近 HISTORY_CAP 条)。 */
    private val history = ConcurrentHashMap<Long, ArrayDeque<LiveChatMessage>>()
    private val ids = AtomicLong(0)

    /** 生成弹幕 id(房间内单调递增即可,客户端按 id 去重)。 */
    fun nextId(): String = ids.incrementAndGet().toString()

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

    /** 广播一条弹幕:先入历史(裁剪到 HISTORY_CAP),再发给房间全部在线会话。 */
    suspend fun broadcast(liveId: Long, message: LiveChatMessage) {
        val buf = history.getOrPut(liveId) { ArrayDeque() }
        mutex.withLock {
            buf.addLast(message)
            while (buf.size > HISTORY_CAP) buf.removeFirst()
        }
        val text = """{"type":"chat","data":${chatJson.encodeToString(LiveChatMessage.serializer(), message)}}"""
        val targets = sessions[liveId]?.toList() ?: return
        targets.forEach { s ->
            runCatching { s.send(Frame.Text(text)) }
                .onFailure { log.debug("live-chat: drop dead session in live {}", liveId) }
        }
    }

    /** 最近弹幕(新连接历史 / REST 兜底),按时间正序。 */
    fun historyOf(liveId: Long, limit: Int = HISTORY_CAP): List<LiveChatMessage> {
        val buf = history[liveId] ?: return emptyList()
        val items = buf.toList()
        return if (items.size <= limit) items else items.subList(items.size - limit, items.size)
    }

    /** 整段历史 JSON(connected 帧内嵌用)。 */
    fun historyJson(liveId: Long, limit: Int = HISTORY_CAP): String =
        chatJson.encodeToString(ListSerializer(LiveChatMessage.serializer()), historyOf(liveId, limit))

    /** 下播:通知房间全部连接 live-ended 并清空会话与历史。 */
    suspend fun closeRoom(liveId: Long) {
        val targets = sessions.remove(liveId)?.toList() ?: emptyList()
        history.remove(liveId)
        targets.forEach { s ->
            runCatching { s.send(Frame.Text("""{"type":"live-ended"}""")) }
            runCatching { s.close() }
        }
    }

    companion object {
        const val HISTORY_CAP = 50
    }
}