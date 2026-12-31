package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.BadRequestException
import com.ripple.server.services.AppServices
import io.ktor.http.ContentType
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.server.request.header
import io.ktor.server.request.receiveStream
import io.ktor.server.response.header
import io.ktor.server.response.respond
import io.ktor.server.response.respondOutputStream
import io.ktor.server.response.respondText
import io.ktor.server.routing.Route
import io.ktor.server.routing.get
import io.ktor.server.routing.head
import io.ktor.server.routing.post
import java.io.ByteArrayOutputStream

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
            ?.takeIf { it.startsWith("videos/") || it.startsWith("uploads/") || it.startsWith("images/") || it.startsWith("replays/") } // 防路径穿越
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

/**
 * 私信图片上传(阶段 5b):POST 原始字节 → 写入 S3 → 返回可直接用于消息的相对 URL。
 * 注册在 /api/v1 的 authenticate 块内,最终路径 `POST /api/v1/media/upload-image`;
 * Content-Type 须为 image/jpeg|png|gif|webp,大小 ≤10MB(声明值与实际读取双重校验)。
 * 返回的 `/media/images/...` 相对 URL 作为 image 消息的 content 发送,
 * 客户端拼 apiBaseUrl 后经 [mediaRoutes] 代理展示。
 */
fun Route.mediaUploadRoutes(services: AppServices) {
    val maxImageBytes = 10L * 1024 * 1024
    val allowed = mapOf(
        "image/jpeg" to "jpg",
        "image/png" to "png",
        "image/gif" to "gif",
        "image/webp" to "webp",
    )

    post("/media/upload-image") {
        val rawCt = call.request.headers[HttpHeaders.ContentType].orEmpty()
        val mime = rawCt.substringBefore(';').trim().lowercase() // 去参数(如 charset),只留 image/png 等基类型
        val ext = allowed[mime] ?: throw BadRequestException("unsupported image format: $mime (need jpeg/png/gif/webp)")
        val declared = call.request.header(HttpHeaders.ContentLength)?.toLongOrNull()
            ?: throw BadRequestException("Content-Length header required")
        if (declared !in 1..maxImageBytes) {
            throw BadRequestException("image size must be 1..$maxImageBytes bytes")
        }

        // 限量流式读取:防伪造/超限 Content-Length 撑爆内存。
        val input = call.receiveStream()
        val buffer = ByteArray(16 * 1024)
        val out = ByteArrayOutputStream()
        var total = 0L
        while (true) {
            val read = input.read(buffer)
            if (read <= 0) break
            total += read
            if (total > maxImageBytes) throw BadRequestException("image too large")
            out.write(buffer, 0, read)
        }
        if (total != declared) {
            throw BadRequestException("size mismatch: declared $declared, received $total")
        }

        val key = "images/${call.currentUserId()}/${java.util.UUID.randomUUID()}.$ext"
        services.s3Storage.putObject(key, out.toByteArray(), mime)
        call.respond(ApiResponse.success(mapOf("url" to "/media/$key")))
    }
}