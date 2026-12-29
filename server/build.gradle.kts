plugins {
    kotlin("jvm") version "2.0.21"
    kotlin("plugin.serialization") version "2.0.21"
    id("io.ktor.plugin") version "3.2.5"
    application
}

group = "com.ripple"
version = "0.1.0"

repositories {
    // 国内网络直连 Maven Central 易被断连,优先走阿里云镜像。
    maven { url = uri("https://maven.aliyun.com/repository/public") }
    mavenCentral()
}

kotlin {
    jvmToolchain(17)
}

dependencies {
    // ---- Ktor server ----
    implementation("io.ktor:ktor-server-core-jvm")
    implementation("io.ktor:ktor-server-netty-jvm")
    implementation("io.ktor:ktor-server-content-negotiation-jvm")
    implementation("io.ktor:ktor-serialization-kotlinx-json-jvm")
    implementation("io.ktor:ktor-server-auth-jvm")
    implementation("io.ktor:ktor-server-auth-jwt-jvm")
    implementation("io.ktor:ktor-server-compression-jvm")
    implementation("io.ktor:ktor-server-call-logging-jvm")
    implementation("io.ktor:ktor-server-status-pages-jvm")
    implementation("io.ktor:ktor-server-default-headers-jvm")
    // 阶段 5:私信 WebSocket 实时通道
    implementation("io.ktor:ktor-server-websockets-jvm")

    // ---- Logging ----
    implementation("ch.qos.logback:logback-classic:1.5.12")

    // ---- Data layer ----
    implementation("org.jetbrains.exposed:exposed-core:0.56.0")
    implementation("org.jetbrains.exposed:exposed-jdbc:0.56.0")
    implementation("org.postgresql:postgresql:42.7.4")
    implementation("com.zaxxer:HikariCP:5.1.0")
    implementation("org.flywaydb:flyway-core:10.20.1")
    implementation("org.flywaydb:flyway-database-postgresql:10.20.1")

    // ---- Security utilities ----
    implementation("at.favre.lib:bcrypt:0.10.2")

    // ---- S3 存储(AWS SDK v2;path-style 兼容 SeaweedFS/MinIO)----
    implementation("software.amazon.awssdk:s3:2.29.52")
    implementation("software.amazon.awssdk:url-connection-client:2.29.52")

    // ---- Test ----
    testImplementation(kotlin("test"))
    testImplementation("io.ktor:ktor-server-test-host-jvm")
}

application {
    mainClass.set("com.ripple.server.ApplicationKt")
}
