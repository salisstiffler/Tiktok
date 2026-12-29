-- V2__video_uploads.sql — 视频上传会话跟踪(阶段 2:拍摄上传流水线)
-- 记录 upload-intent 签发的上传会话,用于限流、过期清理与 complete 校验。

CREATE TABLE video_uploads (
    id           BIGSERIAL PRIMARY KEY,
    user_id      BIGINT      NOT NULL REFERENCES users(id),
    object_key   TEXT        NOT NULL,
    status       VARCHAR(16) NOT NULL DEFAULT 'pending',  -- pending | uploaded | transcoding | published | failed | expired
    size_bytes   BIGINT      NOT NULL DEFAULT 0,
    content_type VARCHAR(64) NOT NULL DEFAULT 'video/mp4',
    video_id     BIGINT,
    expires_at   BIGINT      NOT NULL,
    created_at   BIGINT      NOT NULL,
    updated_at   BIGINT      NOT NULL
);
CREATE INDEX idx_video_uploads_user   ON video_uploads(user_id, status);
CREATE INDEX idx_video_uploads_status ON video_uploads(status, expires_at);