-- 阶段 8b:推送设备注册
-- devices:用户设备与推送令牌(FCM/APNs);同一 user+platform+token 唯一,重复注册只刷新时间
CREATE TABLE devices (
    id          BIGSERIAL PRIMARY KEY,
    user_id     BIGINT       NOT NULL REFERENCES users (id),
    platform    VARCHAR(16)  NOT NULL,             -- android | ios | web
    push_token  TEXT         NOT NULL,
    created_at  BIGINT       NOT NULL,
    updated_at  BIGINT       NOT NULL
);

CREATE UNIQUE INDEX ux_devices_user_platform_token ON devices (user_id, platform, push_token);
CREATE INDEX idx_devices_user ON devices (user_id);