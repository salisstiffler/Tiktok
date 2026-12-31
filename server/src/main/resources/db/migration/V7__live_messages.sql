-- 阶段 6d:弹幕持久化。
-- 直播弹幕与礼物弹幕统一落库(发送时写入,非下播批量);直播结束后仍保留,
-- 供历史回放( GET /live/{id}/messages )与审计。快照字段(username/nickname)冗余存储,
-- 用户改名不影响历史弹幕展示。
CREATE TABLE live_messages (
    id          BIGSERIAL PRIMARY KEY,
    live_id     BIGINT      NOT NULL REFERENCES lives (id),
    user_id     BIGINT      NOT NULL REFERENCES users (id),
    username    VARCHAR(64) NOT NULL,
    nickname    VARCHAR(64) NOT NULL,
    content     TEXT        NOT NULL,
    gift_name   VARCHAR(64),
    gift_icon   VARCHAR(16),
    gift_count  INTEGER     NOT NULL DEFAULT 1,
    created_at  BIGINT      NOT NULL
);

CREATE INDEX idx_live_messages_live_created ON live_messages (live_id, created_at DESC);