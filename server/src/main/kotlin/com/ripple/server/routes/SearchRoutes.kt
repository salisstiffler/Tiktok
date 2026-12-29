package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.services.AppServices
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.get

/**
 * 搜索与话题(阶段 4):
 * - /search/videos:视频搜索(描述关键词,热度排序,游标分页)
 * - /search/users:用户搜索
 * - /search/suggest:搜索建议(话题前缀 + 用户)
 * - /hashtags/popular:热门话题榜
 * - /hashtags/{tag}/videos:话题页视频
 */
fun Route.searchRoutes(services: AppServices) {
    get("/search/videos") {
        val query = call.queryParam("q")
        val viewerId = runCatching { call.currentUserId() }.getOrNull()
        call.respond(
            ApiResponse.success(
                services.searchService.searchVideos(
                    query, viewerId, call.limitParam(), call.cursorParam(),
                )
            )
        )
    }

    get("/search/users") {
        val query = call.queryParam("q")
        val viewerId = runCatching { call.currentUserId() }.getOrNull()
        call.respond(ApiResponse.success(services.searchService.searchUsers(query, viewerId, call.limitParam())))
    }

    get("/search/suggest") {
        val query = call.queryParam("q")
        val viewerId = runCatching { call.currentUserId() }.getOrNull()
        call.respond(ApiResponse.success(services.searchService.suggest(query, viewerId)))
    }

    get("/hashtags/popular") {
        call.respond(ApiResponse.success(services.searchService.popularTags(call.limitParam(20))))
    }

    get("/hashtags/{tag}/videos") {
        val tag = call.parameters["tag"].orEmpty()
        val viewerId = runCatching { call.currentUserId() }.getOrNull()
        call.respond(ApiResponse.success(services.searchService.tagVideos(tag, viewerId, call.limitParam())))
    }
}

/** 查询参数(空串安全)。 */
internal fun io.ktor.server.application.ApplicationCall.queryParam(name: String): String =
    request.queryParameters[name]?.trim().orEmpty()