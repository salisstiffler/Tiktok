package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.BadRequestException
import com.ripple.server.services.AppServices
import io.ktor.http.ContentType
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.server.request.header
import io.ktor.server.response.header
import io.ktor.server.response.respond
import io.ktor.server.response.respondOutputStream
import io.ktor.server.response.respondText
import io.ktor.server.routing.Route
import io.ktor.server.routing.get
import io.ktor.server.routing.head

/**
 * 媒体代理:从 S3 流式转发视频/封面,支持 Range 请求(视频拖拽/边下边播)。
 * playlistUrl 存相对路径 `/media/{key}`,客户端自动拼 apiBaseUrl 前缀。
 * 生产环境应替换为 CDN 签名 URL 或 S3 预签名 GET,避免服务端带宽瓶颈。
 */
fun Route.mediaRoutes(services: AppServices) {
    // Ktor 3 通配符参数取不到,改从 RequestConnectionPoint.uri 提取 key(去前导斜杠与查询串)。
    fun io.ktor.server.application.ApplicationCall.mediaKey(): String =
        request.local.uri
            .removePrefix("/media/")
            .substringBefore('?')
            .trimStart('/')
            .takeIf { it.isNotBlank() }
            ?.takeIf { it.startsWith("videos/") || it.startsWith("uploads/") } // 防路径穿越
            ?: throw BadRequestException("invalid media key")

    // HEAD:仅回元数据(播放器预检);Ktor 的 get() 路由不自动处理 HEAD。
    head("/media/{...}") {
        val key = call.mediaKey()
        if (!services.s3Storage.exists(key)) {
            call.respond(HttpStatusCode.NotFound, ApiResponse.error(1004, "media not found"))
            return@head
        }
        call.response.header(HttpHeaders.AcceptRanges, "bytes")
        call.response.header(HttpHeaders.CacheControl, "public, max-age=86400")
        call.respondText("", status = HttpStatusCode.OK)
    }

    get("/media/{...}") {
        val key = call.mediaKey()

        val range = call.request.header(HttpHeaders.Range)
        val obj = try {
            services.s3Storage.getObject(key, range)
        } catch (e: com.ripple.server.domain.NotFoundException) {
            call.respond(HttpStatusCode.NotFound, ApiResponse.error(1004, "media not found"))
            return@get
        }

        val status = if (obj.partial) HttpStatusCode.PartialContent else HttpStatusCode.OK
        call.response.header(HttpHeaders.AcceptRanges, "bytes")
        call.response.header(HttpHeaders.ContentType, obj.contentType ?: ContentType.Application.OctetStream.toString())
        if (obj.partial) obj.contentRange?.let { call.response.header(HttpHeaders.ContentRange, it) }
        if (obj.contentLength > 0) call.response.header(HttpHeaders.ContentLength, obj.contentLength.toString())
        call.response.header(HttpHeaders.CacheControl, "public, max-age=86400")

        val stream = obj.stream
        call.respondOutputStream(ContentType.Application.OctetStream, status) {
            stream.use { input ->
                val buffer = ByteArray(16 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read <= 0) break
                    write(buffer, 0, read)
                }
            }
        }
    }
}