package com.ripple.server.routes

/**
 * 占位路由已随阶段 4–7 落地移除:
 * 搜索/话题 → SearchRoutes,私信 → MessageRoutes,直播 → LiveRoutes,通知 → NotificationRoutes。
 * 后续新阶段的未实现端点可重新引入此模式(501 + 阶段提示,保证客户端契约稳定)。
 */