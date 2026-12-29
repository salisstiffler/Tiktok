package com.ripple.server.db

import com.ripple.server.config.AppConfig
import com.zaxxer.hikari.HikariConfig
import com.zaxxer.hikari.HikariDataSource
import org.flywaydb.core.Flyway
import org.jetbrains.exposed.sql.Database

/** 数据库初始化:连接池(Hikari)+ 结构迁移(Flyway)。 */
object DatabaseFactory {

    lateinit var dataSource: HikariDataSource
        private set

    fun init(config: AppConfig) {
        val hikari = HikariConfig().apply {
            jdbcUrl = config.dbUrl
            username = config.dbUser
            password = config.dbPassword
            maximumPoolSize = config.dbPoolSize
            isAutoCommit = false
            validate()
        }
        dataSource = HikariDataSource(hikari)

        Flyway.configure()
            .dataSource(dataSource)
            .locations("classpath:db/migration")
            .load()
            .migrate()

        Database.connect(dataSource)
    }

    fun shutdown() {
        if (::dataSource.isInitialized) dataSource.close()
    }
}
