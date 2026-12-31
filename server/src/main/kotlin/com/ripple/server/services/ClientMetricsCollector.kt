package com.ripple.server.services

import kotlinx.serialization.Serializable
import java.util.concurrent.ConcurrentHashMap

/**
 * 客户端体验指标(APM)上报 DTO(阶段 8 · L166 闭环)。
 * 客户端 `core/apm/apm.dart` 批量上报首帧/冷启动等时延样本,
 * 服务端聚合出分位数并经 `/admin/metrics` 的 `clientPerformance` 组暴露。
 */
@Serializable
data class ClientMetricEventDto(
    /** 指标类型:first_frame / cold_start / stall / app_launch。 */
    val type: String,
    /** 样本值(毫秒)。 */
    val value: Long,
    /** first_frame 对应的视频 id(可选,便于溯源)。 */
    val videoId: String? = null,
    /** 客户端时间戳(ms,可选)。 */
    val ts: Long? = null,
)

@Serializable
data class ClientMetricBatchRequest(
    val events: List<ClientMetricEventDto>,
)

@Serializable
data class ClientMetricBatchResponse(
    val accepted: Int,
)

/** 单指标聚合摘要(分位数按最近 [ClientMetricsCollector.maxSamples] 个样本计算)。 */
@Serializable
data class MetricSummary(
    val count: Long,
    val p50: Long,
    val p95: Long,
    val p99: Long,
    val min: Long,
    val max: Long,
    val avg: Long,
)

/**
 * 客户端体验指标内存收集器(阶段 8 · L166 闭环)。
 *
 * - 按指标类型分桶,每桶保留最近 [maxSamples] 个样本(环形淘汰),线程安全;
 * - 快照时现算 p50/p95/p99/min/max/avg(样本量 ≤1000,开销可忽略);
 * - **单实例内存态**:多实例部署需换共享后端(Redis/时序库)或 APM 网关,见 docs/06-apm.md;
 * - 只存时延样本不存个体数据,无 PII;进程重启即清零(可接受:指标为趋势观测)。
 */
class ClientMetricsCollector(private val maxSamples: Int = 1000) {

    companion object {
        /** 合法指标类型白名单(防垃圾数据)。 */
        val ALLOWED_TYPES = setOf("first_frame", "cold_start", "stall", "app_launch")

        /** 样本值上限(10 分钟):超过视为脏数据丢弃。 */
        const val MAX_VALUE_MS = 600_000L
    }

    private val samples = ConcurrentHashMap<String, ArrayDeque<Long>>()
    private val lock = Any()

    /** 记录一个样本;类型/值非法返回 false(调用方计入 accepted 之外)。 */
    fun record(type: String, valueMs: Long): Boolean {
        if (type !in ALLOWED_TYPES) return false
        if (valueMs < 0 || valueMs > MAX_VALUE_MS) return false
        synchronized(lock) {
            val dq = samples.getOrPut(type) { ArrayDeque() }
            dq.addLast(valueMs)
            while (dq.size > maxSamples) dq.removeFirst()
        }
        return true
    }

    /** 全部指标的聚合摘要(按类型名排序,保证输出稳定)。 */
    fun summary(): Map<String, MetricSummary> = synchronized(lock) {
        samples.entries.sortedBy { it.key }.associate { (type, dq) ->
            type to summarize(dq.toList())
        }
    }

    private fun summarize(values: List<Long>): MetricSummary {
        if (values.isEmpty()) return MetricSummary(0, 0, 0, 0, 0, 0, 0)
        val sorted = values.sorted()
        val n = sorted.size
        fun pct(p: Double) = sorted[((p / 100.0) * (n - 1)).toInt()]
        return MetricSummary(
            count = n.toLong(),
            p50 = pct(50.0),
            p95 = pct(95.0),
            p99 = pct(99.0),
            min = sorted.first(),
            max = sorted.last(),
            avg = (values.sum() / n),
        )
    }
}