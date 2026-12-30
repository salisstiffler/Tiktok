package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.BadRequestException
import com.ripple.server.domain.CompleteUploadDto
import com.ripple.server.domain.CompleteUploadRequest
import com.ripple.server.domain.CompleteSegmentRequest
import com.ripple.server.domain.UploadIntentDto
import com.ripple.server.domain.UploadIntentRequest
import com.ripple.server.domain.VideoStatusDto
import com.ripple.server.services.AppServices
import io.ktor.http.HttpHeaders
import io.ktor.server.request.header
import io.ktor.server.request.receive
import io.ktor.server.request.receiveStream
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.delete
import io.ktor.server.routing.get
import io.ktor.server.routing.post
import io.ktor.server.routing.put

/** Ktor 3:路径参数经 call.parameters 读取(与查询参数合并)。 */
internal fun io.ktor.server.application.ApplicationCall.videoPathId(): Long =
    parameters["id"]?.toLongOrNull()
        ?: throw com.ripple.server.domain.BadRequestException("invalid video id")

fun Route.videoRoutes(services: AppServices) {
    get("/videos/{id}") {
        val viewerId = runCatching { call.currentUserId() }.getOrNull()
        call.respond(ApiResponse.success(services.videoService.detail(call.videoPathId(), viewerId)))
    }

    get("/videos/{id}/status") {
        val status = services.videoService.status(call.videoPathId(), call.currentUserId())
        call.respond(ApiResponse.success(status))
    }

    delete("/videos/{id}") {
        services.videoService.delete(call.videoPathId(), call.currentUserId())
        call.respond(ApiResponse.success(mapOf("ok" to true)))
    }

    // ---- 上传管线(阶段 2,架构文档 §3.5)----

    /** 1. 签发上传会话:限流 + 返回中转上传 URL。 */
    post("/videos/upload-intent") {
        val request = call.receive<UploadIntentRequest>()
        val result = services.uploadService.createIntent(
            userId = call.currentUserId(),
            sizeBytes = request.sizeBytes,
            contentType = request.contentType,
            durationMs = request.durationMs,
        )
        call.respond(ApiResponse.success(
            UploadIntentDto(
                uploadId = result.uploadId,
                objectKey = result.objectKey,
                uploadUrl = result.uploadUrl,
                expiresAt = result.expiresAt,
                maxDurationMs = result.maxDurationMs,
            )
        ))
    }

    /** 2. 中转上传:PUT 原始字节,服务端流式写入 S3(同源,规避浏览器 CORS)。 */
    put("/videos/upload/{uploadId}") {
        val uploadId = call.parameters["uploadId"]?.toLongOrNull()
            ?: throw BadRequestException("invalid upload id")
        val contentLength = call.request.header(HttpHeaders.ContentLength)?.toLongOrNull()
            ?: throw BadRequestException("Content-Length header required")
        services.uploadService.uploadContent(
            userId = call.currentUserId(),
            uploadId = uploadId,
            data = call.receiveStream(),
            contentLength = contentLength,
        )
        call.respond(ApiResponse.success(mapOf("ok" to true)))
    }

    /** 3. 完成:校验会话与 S3 对象 → 创建视频(processing)→ Worker 转码后自动 published。 */
    post("/videos/complete") {
        val request = call.receive<CompleteUploadRequest>()
        val result = services.uploadService.complete(
            userId = call.currentUserId(),
            uploadId = request.uploadId,
            description = request.description,
        )
        // 阶段 4:发布时从描述中提取 #话题 并挂接(失败不影响发布)
        runCatching { services.searchService.linkHashtags(result.videoId, request.description) }
            .onFailure { /* 话题挂接失败仅记录,不阻断发布 */ }
        call.respond(ApiResponse.success(CompleteUploadDto(videoId = result.videoId.toString(), status = result.status)))
    }

    /** 3b. 分段拍摄完成(阶段 8):按顺序拼接多段上传会话 → FFmpeg concat → 创建视频(processing)。 */
    post("/videos/complete-segment") {
        val request = call.receive<CompleteSegmentRequest>()
        val uploadIds = request.uploadIds.mapNotNull { it.toLongOrNull() }
        if (uploadIds.size != request.uploadIds.size) throw BadRequestException("invalid uploadIds")
        val result = services.uploadService.completeSegment(
            userId = call.currentUserId(),
            uploadIds = uploadIds,
            description = request.description,
        )
        runCatching { services.searchService.linkHashtags(result.videoId, request.description) }
            .onFailure { /* 话题挂接失败仅记录,不阻断发布 */ }
        call.respond(ApiResponse.success(CompleteUploadDto(videoId = result.videoId.toString(), status = result.status)))
    }

    /** 分享埋点(阶段 3):计数 +1,客户端随后自行唤起分享面板。 */
    post("/videos/{id}/share") {
        val id = call.videoPathId()
        services.videoService.share(id, call.currentUserId())
        call.respond(ApiResponse.success(mapOf("shareCount" to services.videoService.detail(id, null).shareCount)))
    }
}