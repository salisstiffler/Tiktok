# Ripple 电商与广告框架

> 阶段 9 · 商业化预留。本文给出电商(TikTok Shop 式)与广告系统的架构设计、当前已落地的只读框架,以及后续演进路线。当前实现为**框架预留**:商品目录与广告位的只读查询已可用,交易与投放闭环为后续阶段。

## 1. 目标与边界
- **电商**:在短视频/直播场景中挂载商品,用户浏览→下单→支付→履约,创作者可带货。
- **广告**:信息流/个人主页/直播等广告位投放,按权重/竞价轮播,支撑品牌合作与效果广告。
- **本阶段边界**:仅落地**数据模型 + 只读查询框架**(商品目录、广告位投放),交易闭环(购物车/订单/结算/履约)与广告投放闭环(竞价/频控/归因)为后续演进。

## 2. 数据模型(已落地)
Flyway `V11__commerce.sql`,Exposed 定义见 `db/Tables.kt`(`Products`/`Ads`)。

### products(商品目录)
| 列 | 类型 | 说明 |
|---|---|---|
| id | BIGSERIAL | 主键 |
| title / description | VARCHAR | 标题/描述 |
| price_cents | BIGINT | 单价(分,避免浮点误差) |
| currency | VARCHAR(8) | 币种(默认 CNY) |
| image_url / landing_url | VARCHAR | 商品图/购买跳转链接 |
| category | VARCHAR(64) | 分类(索引) |
| enabled | BOOLEAN | 上架开关 |
| created_at | BIGINT | 创建时间(ms) |

### ads(广告投放)
| 列 | 类型 | 说明 |
|---|---|---|
| id | BIGSERIAL | 主键 |
| advertiser_name / title | VARCHAR | 广告主/标题 |
| image_url / landing_url | VARCHAR | 素材图/落地页 |
| placement | VARCHAR(32) | 广告位:feed\|profile\|live(索引) |
| weight | INTEGER | 轮询权重 |
| enabled | BOOLEAN | 投放开关 |
| created_at | BIGINT | 创建时间(ms) |

## 3. 服务端框架(已落地)
分层沿用既有约定:路由 → 服务 → 仓储。

- `CommerceRepository`:商品列表(可选 `category` 过滤)/商品详情/广告位投放(按 `weight` 降序)。
- `CommerceService`:薄封装,后续交易/投放编排在此层。
- `CommerceRoutes`(公开只读,注册于 `/api/v1`):
  - `GET /products?category=&limit=` 商品目录
  - `GET /products/{id}` 商品详情(不存在→404,code=1004)
  - `GET /ads?placement=feed&limit=` 广告位投放(未知 placement→空列表)
- DTO:`ProductDto`/`AdDto`(id 以字符串下发,规避 JS 大整数精度问题)。
- E2E:`server/e2e-commerce.ps1`(14 项断言:目录/过滤/详情/404/广告位/空 placement)。

## 4. 后续演进路线
### 4.1 电商(TikTok Shop 式)
1. **卖家体系**:用户申请入驻→资质审核→店铺;`products` 增加 `seller_id`、库存、SKU、物流模板。
2. **商品挂载**:视频/直播关联商品(`video_products` 关联表),客户端商品卡片/小黄车。
3. **购物车与订单**:购物车、下单(锁库存)、订单状态机(待支付/已支付/发货/完成/退款)。
4. **支付结算**:接支付渠道(支付宝/微信/卡),回调幂等入账;平台抽佣与卖家结算。
5. **履约与售后**:物流对接、退款/退货、评价。

### 4.2 广告
1. **投放管理**:广告主自助投放(预算/定向/排期),`ads` 扩展定向与预算字段。
2. **投放策略**:加权随机→竞价(eCPM/oCPM)、频控、去重;当前为确定性 weight 降序,生产替换为策略引擎。
3. **feed 注入**:广告混排进推荐流(控制频次,如每 N 条 1 广告),复用 `RecommendationService`。
4. **归因与计费**:曝光/点击埋点(复用阶段 8c 事件体系)、反作弊、结算。

### 4.3 与现有模块的集成点
- **推荐流**(`RecommendationService`/`FeedService`):广告与商品内容混排。
- **金币/钱包**(`GiftRepository`/`coin_balance`):电商支付与广告结算可共用钱包或独立支付通道(建议独立,避免与直播打赏混淆)。
- **事件埋点**(`EventRepository`):商品曝光/点击/下单事件纳入推荐与归因。
- **内容审核**(`ModerationReports`):商品与广告素材需审核(复用审核管线)。

## 5. 非功能考量
- **价格精度**:一律用分(BIGINT),杜绝浮点。
- **幂等**:下单/支付回调必须幂等(订单号唯一约束)。
- **合规**:广告需标识"广告";电商需营业执照/资质展示、退换货政策。
- **风控**:刷单、虚假广告、违禁品需审核 + 风控规则。