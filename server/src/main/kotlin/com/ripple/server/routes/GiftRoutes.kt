package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.RechargeRequest
import com.ripple.server.domain.SendGiftRequest
import com.ripple.server.domain.WalletDto
import com.ripple.server.services.AppServices
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.get
import io.ktor.server.routing.post

/**
 * 礼物与钱包路由(阶段 6c):
 * - GET  /gifts:礼物目录(公开只读;当前注册在登录块内,客户端进直播间前拉取)
 * - GET  /wallet:当前用户金币余额
 * - POST /wallet/recharge {amount}:充值(演示接口,1..1,000,000;生产接支付回调)
 * - POST /live/{id}/gifts {giftId, count}:发送礼物(扣余额 + 记录 + 礼物弹幕广播)
 * TODO(生产): 支付渠道对接与订单幂等、礼物连击(combo)、主播收入分成、礼物榜。
 */
fun Route.giftRoutes(services: AppServices) {
    get("/gifts") {
        call.respond(ApiResponse.success(services.giftService.catalog()))
    }

    get("/wallet") {
        call.respond(ApiResponse.success(WalletDto(services.giftService.balance(call.currentUserId()))))
    }

    post("/wallet/recharge") {
        val request = call.receive<RechargeRequest>()
        val balance = services.giftService.recharge(call.currentUserId(), request.amount)
        call.respond(ApiResponse.success(WalletDto(balance)))
    }

    post("/live/{id}/gifts") {
        val id = call.parameters["id"]?.toLongOrNull()
            ?: throw com.ripple.server.domain.BadRequestException("invalid live id")
        val request = call.receive<SendGiftRequest>()
        val response = services.giftService.send(id, call.currentUserId(), request.giftId, request.count)
        call.respond(ApiResponse.success(response))
    }
}