-- 阶段 7:通知中心
-- notifications:用户级通知(点赞/评论/关注/系统),游标分页(user_id + created_at 降序)
CREATE TABLE notifications (
    id           BIGSERIAL PRIMARY KEY,
    user_id      BIGINT       NOT NULL REFERENCES users (id),
    actor_id     BIGINT       REFERENCES users (id),
    type         VARCHAR(24)  NOT NULL,             -- like | comment | follow | system
    target_type  VARCHAR(24),                       -- video | comment | user | null
    target_id    BIGINT,
    video_id     BIGINT,                            -- 关联视频(便于客户端跳转播放页)
    content      TEXT,                              -- 摘要文案(如评论内容片段)
    read         BOOLEAN      NOT NULL DEFAULT FALSE,
    created_at   BIGINT       NOT NULL
);

CREATE INDEX idx_notifications_user ON notifications (user_id, created_at DESC);
CREATE INDEX idx_notifications_unread ON notifications (user_id) WHERE read = FALSE;

-- 搜索加速:开发环境用 ILIKE 即可;生产建议 pg_trgm GIN 索引(见架构文档 §4.2)
-- CREATE EXTENSION IF NOT EXISTS pg_trgm;
-- CREATE INDEX idx_videos_desc_trgm ON videos USING gin (description gin_trgm_ops);