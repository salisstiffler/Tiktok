package com.ripple.server.services

import org.slf4j.LoggerFactory

/**
 * 推送分发抽象(阶段 8b)。
 *
 * 生产实现应接 FCM(HTTP v1)/ APNs;本仓库无凭证,提供两个实现:
 * - [LoggingPushDispatcher]:开发默认,仅打日志(验证链路)。
 * - [NoopPushDispatcher]:显式关闭。
 *
 * 分发失败不得影响主流程(通知落库已成功),实现内部自行兜底。
 */
interface PushDispatcher {
    /** 向用户的全部已注册设备推送;[title]/[body] 为展示文案。 */
    fun dispatch(userId: Long, title: String, body: String)
}

/** 开发实现:记录目标设备与文案,不真正外发。 */
class LoggingPushDispatcher : PushDispatcher {
    private val log = LoggerFactory.getLogger(javaClass)

    override fun dispatch(userId: Long, title: String, body: String) {
        log.info("[push] user=$userId title='$title' body='$body' (logging-only, FCM/APNs 未接入)")
    }
}

/** 关闭推送(测试/本地)。 */
class NoopPushDispatcher : PushDispatcher {
    override fun dispatch(userId: Long, title: String, body: String) = Unit
}