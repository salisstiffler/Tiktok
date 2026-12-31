-- 阶段 9:电商/广告框架(预留)
-- products:商品目录(电商基础;本阶段为只读框架,卖家入驻/下单/结算为后续演进,见 docs/05-commerce-ads.md)
CREATE TABLE products (
    id          BIGSERIAL PRIMARY KEY,
    title       VARCHAR(128) NOT NULL,
    description VARCHAR(512) NOT NULL DEFAULT '',
    price_cents BIGINT       NOT NULL DEFAULT 0,          -- 单价(分)
    currency    VARCHAR(8)   NOT NULL DEFAULT 'CNY',
    image_url   VARCHAR(512) NOT NULL DEFAULT '',
    landing_url VARCHAR(512) NOT NULL DEFAULT '',         -- 购买跳转链接
    category    VARCHAR(64)  NOT NULL DEFAULT '',
    enabled     BOOLEAN      NOT NULL DEFAULT TRUE,
    created_at  BIGINT       NOT NULL
);
CREATE INDEX idx_products_category ON products (category);

-- ads:广告投放(信息流/个人主页等广告位;按 weight 轮询)
CREATE TABLE ads (
    id              BIGSERIAL PRIMARY KEY,
    advertiser_name VARCHAR(128) NOT NULL,
    title           VARCHAR(128) NOT NULL,
    image_url       VARCHAR(512) NOT NULL DEFAULT '',
    landing_url     VARCHAR(512) NOT NULL DEFAULT '',
    placement       VARCHAR(32)  NOT NULL DEFAULT 'feed', -- 广告位:feed|profile|live
    weight          INTEGER      NOT NULL DEFAULT 1,      -- 轮询权重
    enabled         BOOLEAN      NOT NULL DEFAULT TRUE,
    created_at      BIGINT       NOT NULL
);
CREATE INDEX idx_ads_placement ON ads (placement);

-- 演示种子数据(生产由运营后台维护)
INSERT INTO products (title, description, price_cents, currency, image_url, landing_url, category, created_at) VALUES
    ('Ripple 限定帆布包', '电商框架演示商品', 9900,  'CNY', '', '', 'merch', (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT),
    ('Ripple 贴纸套装',   '电商框架演示商品', 1900,  'CNY', '', '', 'merch', (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT),
    ('创作者工具会员月卡', '电商框架演示商品', 5000,  'CNY', '', '', 'digital', (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT);

INSERT INTO ads (advertiser_name, title, landing_url, placement, weight, created_at) VALUES
    ('Ripple Ads', '信息流广告位示例', '', 'feed', 3, (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT),
    ('Ripple Ads', '品牌合作示例位',   '', 'feed', 1, (EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT);