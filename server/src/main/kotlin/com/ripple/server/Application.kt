package com.ripple.server

import com.ripple.server.config.AppConfig
import com.ripple.server.db.DatabaseFactory
import com.ripple.server.db.SeedRunner
import com.ripple.server.plugins.configureHttpPlugins
import com.ripple.server.plugins.configureSecurity
import com.ripple.server.routes.configureRouting
import com.ripple.server.services.AppServices
import io.ktor.server.application.Application
import io.ktor.server.application.ApplicationStopped
import io.ktor.server.application.install
import io.ktor.server.engine.embeddedServer
import io.ktor.server.netty.Netty

fun main() {
    val config = AppConfig.load()
    val services = AppServices(config)

    embeddedServer(Netty, port = config.port, host = "0.0.0.0", module = { module(config, services) })
        .start(wait = true)
}

fun Application.module(config: AppConfig, services: AppServices) {
    // 数据层:连接池 + Flyway 迁移 + 可选演示数据
    DatabaseFactory.init(config)
    if (config.seedDemoData) SeedRunner.runIfEnabled()

    configureHttpPlugins()
    configureSecurity(config, services)
    configureRouting(services)

    // 阶段 2:转码 Worker(随应用生命周期运行,应用停止时协程自动取消)。
    services.transcodeWorker.start(this)

    monitor.subscribe(ApplicationStopped) {
        DatabaseFactory.shutdown()
    }

    environment.log.info("Ripple server started on port ${config.port}")
}
