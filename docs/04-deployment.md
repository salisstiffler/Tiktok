# Ripple 部署与多区域架构

> 阶段 9 · 规模化。本文给出生产单区域部署拓扑、多区域演进、容量规划、SLO 与发布回滚策略。本地开发操作见 `ai-knowledge-base/runbook.md`。

## 1. 目标与原则
- **服务无状态**:API(Ktor/Netty)实例无状态,会话走 JWT、实时状态在 Redis/WS 网关,可任意水平扩展。
- **数据与计算分离**:PostgreSQL / Redis / 对象存储 / SRS 独立服务,各自扩展。
- **故障安全**:依赖故障应降级而非级联失败(如 SRS 不可用不影响直播元数据接口,见 `SrsClient` 2s 超时降级)。
- **可观测先行**:上线前即接 `/health` 存活探针 + `/admin/metrics` 指标 + 延迟 SLO。

## 2. 单区域生产拓扑
```
              Internet
                 |
         [LB / Ingress]   (TLS 终结、健康检查、限流)
                 |
    +------------+------------+
    |      |      |      |    |
   API    API    API    WS   ...      (Ktor 实例,无状态,水平扩展)
    |      |      |      |
    +------------+------------+
       |          |         \
  [PostgreSQL] [Redis]  [S3/SeaweedFS]   [SRS 集群]
   (主 + 只读   (缓存/    (媒体对象 +      (RTMP 推流 /
    副本)       Stream)   HLS/FLV 源站)     HLS/FLV 分发)
```
- **API 层**:LB 后 N 实例,滚动更新,`/health` 作健康检查。
- **PostgreSQL**:主 + 只读副本(feed/搜索读多写少);Hikari 连接池按实例数调优,避免连接风暴。
- **Redis**:feed 推荐缓存、实时消息 / WS 状态、转码 Stream。
- **对象存储**:SeaweedFS(开发)→ 生产用 S3 兼容(MinIO 集群 / 云 S3),媒体经 CDN 分发。
- **SRS**:推流(RTMP)与分发(HLS/FLV)分离;多节点 SRS + 源站/边缘。

## 3. 多区域部署
**动机**:降低延迟(就近接入)、可用性(区域级故障)、合规(数据驻留)。

### 3.1 拓扑选项
- **方案 A · 共享数据层(只读副本)**:API 多区域部署,PostgreSQL 主在家区域,其余区域用只读副本 + 本地 Redis 缓存。适合读多写少、写延迟要求不高的场景。
- **方案 B · 区域自包含 + 异步复制**:每区域独立 API+DB+缓存,跨区域异步复制(逻辑复制 / CDC)。可用性更高,但需处理冲突与全局唯一 ID。
- **建议**:先方案 A(简单、延迟低),随规模演进到方案 B。

### 3.2 关键点
- **全局唯一 ID**:主键跨区域不可依赖自增(会冲突),用 Snowflake / 号段(用户、视频、直播 ID)。
- **数据驻留与分区**:用户数据按区域分片(如 EU 用户存 EU 区),满足 GDPR 式要求;数据导出 / 删除已有基础(阶段 7e/7f)。
- **媒体分发**:对象存储 + CDN 全球边缘缓存;HLS/FLV 经多区域 SRS 边缘或直接上 CDN。
- **路由**:geo DNS / Anycast 将用户就近接入;跨区域故障回退。
- **故障转移与 DR**:主区域故障 → 只读副本提升为主(或切区域);按业务定 RPO/RTO(建议 RPO ≤ 5min、RTO ≤ 30min)。

## 4. 容量规划
- **基线**(开发单实例,见 runbook):feed 吞吐 ~240 req/s 趋饱和,p95 ~270ms,瓶颈为 DB 连接池。
- **估算**:日活 × 人均 feed 请求频率 → 峰值 QPS;预留 2–3 倍余量。
- **扩展路径**(按性价比排序):
  1. 加 API 实例(无状态,线性扩展)。
  2. feed/搜索结果加 Redis 缓存(降 DB 读压力)。
  3. PostgreSQL 只读副本(读扩展)+ 连接池调优(PgBouncer)。
  4. 对象存储 / CDN 扩容(媒体带宽)。
  5. 分库分表 / 分区(单表过大时)。
- **压测**:以生产规格硬件复测 `server/tools/FeedLoadTest.java`,定单实例容量与 SLO。

## 5. SLO 与监控
- **存活 / 就绪**:`/health`(code=0)。
- **指标**:`/admin/metrics`(X-Admin-Key)——用户/视频/上传/互动/社交/直播/变现/审核计数 + DB/SRS 依赖健康。
- **SLO 建议**(示例,按业务校准):feed p95 < 300ms、可用性 99.9%、上传成功率 > 99%。
- **告警**:`dependencies.*=false` 持续、`uploads.failed` 增长、`moderation.reportsPending` 积压、p95 超阈值。

## 6. 发布与回滚
- **镜像**:`docker build -t ripple/server:$(git rev-parse --short HEAD) server/`。
- **迁移**:Flyway 启动自动执行;**保持向后兼容**(先加列后删列),故无需回滚迁移。
- **策略**:滚动更新(逐副本替换,`/health` 通过才计入)或蓝绿 / 金丝雀;异常回退上一镜像标签。
- **配置**:敏感密钥(JWT、ADMIN_API_KEY、DB/S3 凭证、FCM)经环境变量 / 密钥管理注入,绝不入库。