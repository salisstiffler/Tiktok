-- 阶段 6c:直播礼物与钱包
-- gifts:礼物目录(静态配置,内置初始数据);icon 为 emoji,客户端按文本渲染
CREATE TABLE gifts (
    id          BIGSERIAL PRIMARY KEY,
    name        VARCHAR(64)  NOT NULL,
    icon        VARCHAR(16)  NOT NULL,
    coin_price  INTEGER      NOT NULL,             -- 金币单价
    sort_order  INTEGER      NOT NULL DEFAULT 0,
    enabled     BOOLEAN      NOT NULL DEFAULT TRUE
);

-- live_gifts:礼物发送记录(持久化;主播收入统计与直播间礼物榜用)
CREATE TABLE live_gifts (
    id          BIGSERIAL PRIMARY KEY,
    live_id     BIGINT       NOT NULL REFERENCES lives (id),
    sender_id   BIGINT       NOT NULL REFERENCES users (id),
    receiver_id BIGINT       NOT NULL REFERENCES users (id),  -- = lives.anchor_id
    gift_id     BIGINT       NOT NULL REFERENCES gifts (id),
    gift_count  INTEGER      NOT NULL DEFAULT 1,
    coin_total  INTEGER      NOT NULL,
    created_at  BIGINT       NOT NULL
);

CREATE INDEX idx_live_gifts_live     ON live_gifts (live_id);
CREATE INDEX idx_live_gifts_receiver ON live_gifts (receiver_id);
CREATE INDEX idx_live_gifts_sender   ON live_gifts (sender_id);

-- 用户金币余额(钱包)。充值为演示接口,生产应接支付渠道回调(见 ADR-018 后续)。
ALTER TABLE users ADD COLUMN coin_balance BIGINT NOT NULL DEFAULT 0;

-- 初始礼物目录
INSERT INTO gifts (name, icon, coin_price, sort_order) VALUES
    ('玫瑰',   '🌹',   10, 1),
    ('爱心',   '❤️',   20, 2),
    ('甜甜圈', '🍩',   50, 3),
    ('火箭',   '🚀',  100, 4),
    ('皇冠',   '👑',  500, 5),
    ('跑车',   '🏎️', 1000, 6);