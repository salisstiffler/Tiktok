package com.ripple.server.services

import com.ripple.server.config.AppConfig
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.time.Duration

/**
 * SRS 流媒体服务器状态客户端(阶段 9)。
 *
 * 查询 SRS HTTP API(默认 1985 端口)判断某个流是否正在推流。
 * 所有调用 2 秒超时,任何异常都降级为「未在推流」——SRS 不可用绝不影响
 * 直播元数据接口可用性(开播/广场/详情照常返回,仅 streaming 标记为 false)。
 */
class SrsClient(private val config: AppConfig) {

    private val http: HttpClient = HttpClient.newBuilder()
        .connectTimeout(Duration.ofSeconds(2))
        .build()

    private val json = Json { ignoreUnknownKeys = true }

    /** 当前正在推流的 streamKey 集合(单次 API 调用,广场列表复用)。 */
    fun liveStreamKeys(): Set<String> = runCatching {
        val request = HttpRequest.newBuilder(URI("${config.srsApiBase}/api/v1/streams/"))
            .timeout(Duration.ofSeconds(2))
            .GET()
            .build()
        val response = http.send(request, HttpResponse.BodyHandlers.ofString())
        if (response.statusCode() != 200) return@runCatching emptySet()
        val root = json.parseToJsonElement(response.body()).jsonObject
        val streams = root["streams"]?.jsonArray ?: return@runCatching emptySet()
        streams.mapNotNull { element ->
            val obj = element.jsonObject
            val publishing = obj["publish"]?.jsonObject?.get("active")?.jsonPrimitive?.content == "true"
            val name = obj["name"]?.jsonPrimitive?.content
            if (publishing && !name.isNullOrBlank()) name else null
        }.toSet()
    }.getOrDefault(emptySet())

    /** 单个流是否在推流。 */
    fun isLive(streamKey: String): Boolean = liveStreamKeys().contains(streamKey)

    /** 阶段 9 监控:SRS HTTP API 是否可达(供 /admin/metrics 依赖健康检查)。任何 HTTP 响应即视为可达。 */
    fun ping(): Boolean = runCatching {
        val request = HttpRequest.newBuilder(URI("${config.srsApiBase}/api/v1/streams/"))
            .timeout(Duration.ofSeconds(2))
            .GET()
            .build()
        val response = http.send(request, HttpResponse.BodyHandlers.discarding())
        response.statusCode() < 500
    }.getOrDefault(false)
}