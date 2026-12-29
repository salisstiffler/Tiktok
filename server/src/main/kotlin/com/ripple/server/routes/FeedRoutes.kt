package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.services.AppServices
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.get

fun Route.feedRoutes(services: AppServices) {
    get("/feed/following") {
        val limit = call.limitParam()
        val cursor = call.cursorParam()
        call.respond(ApiResponse.success(services.feedService.following(call.currentUserId(), limit, cursor)))
    }

    get("/feed/for-you") {
        val limit = call.limitParam()
        val cursor = call.cursorParam()
        call.respond(ApiResponse.success(services.feedService.forYou(call.currentUserId(), limit, cursor)))
    }
}
