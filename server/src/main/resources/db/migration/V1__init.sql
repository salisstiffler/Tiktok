-- V1__init.sql — Ripple 核心表结构(与 docs/ai-knowledge-base/domain-model.md 同步)

CREATE TABLE users (
    id              BIGSERIAL PRIMARY KEY,
    username        VARCHAR(64)  NOT NULL,
    phone           VARCHAR(32),
    email           VARCHAR(255),
    password_hash   VARCHAR(255),
    nickname        VARCHAR(64)  NOT NULL DEFAULT '',
    avatar_url      TEXT,
    bio             TEXT         NOT NULL DEFAULT '',
    status          VARCHAR(16)  NOT NULL DEFAULT 'active',   -- active | banned | deleted
    follower_count  BIGINT       NOT NULL DEFAULT 0,
    following_count BIGINT       NOT NULL DEFAULT 0,
    created_at      BIGINT       NOT NULL,
    updated_at      BIGINT       NOT NULL,
    CONSTRAINT uq_users_username UNIQUE (username),
    CONSTRAINT uq_users_phone    UNIQUE (phone),
    CONSTRAINT uq_users_email    UNIQUE (email)
);

CREATE TABLE refresh_tokens (
    id          BIGSERIAL PRIMARY KEY,
    jti         VARCHAR(64) NOT NULL UNIQUE,
    user_id     BIGINT      NOT NULL REFERENCES users(id),
    expires_at  BIGINT      NOT NULL,
    revoked     BOOLEAN     NOT NULL DEFAULT FALSE,
    created_at  BIGINT      NOT NULL
);
CREATE INDEX idx_refresh_tokens_user ON refresh_tokens(user_id);

CREATE TABLE videos (
    id              BIGSERIAL PRIMARY KEY,
    author_id       BIGINT      NOT NULL REFERENCES users(id),
    description     TEXT        NOT NULL DEFAULT '',
    status          VARCHAR(24) NOT NULL DEFAULT 'processing', -- processing | pending_review | published | blocked | unlisted | deleted
    duration_ms     BIGINT      NOT NULL DEFAULT 0,
    cover_url       TEXT,
    source_key      TEXT,
    like_count      BIGINT      NOT NULL DEFAULT 0,
    comment_count   BIGINT      NOT NULL DEFAULT 0,
    share_count     BIGINT      NOT NULL DEFAULT 0,
    favorite_count  BIGINT      NOT NULL DEFAULT 0,
    created_at      BIGINT      NOT NULL,
    published_at    BIGINT
);
CREATE INDEX idx_videos_author     ON videos(author_id, created_at DESC);
CREATE INDEX idx_videos_feed       ON videos(status, like_count DESC, created_at DESC);

CREATE TABLE video_assets (
    id            BIGSERIAL PRIMARY KEY,
    video_id      BIGINT      NOT NULL REFERENCES videos(id),
    variant       VARCHAR(16) NOT NULL,          -- 360p | 720p | 1080p
    playlist_url  TEXT        NOT NULL,
    bitrate_kbps  INTEGER     NOT NULL DEFAULT 0,
    codec         VARCHAR(16) NOT NULL DEFAULT 'h264',
    width         INTEGER     NOT NULL DEFAULT 0,
    height        INTEGER     NOT NULL DEFAULT 0,
    ready         BOOLEAN     NOT NULL DEFAULT FALSE
);
CREATE INDEX idx_video_assets_video ON video_assets(video_id);

CREATE TABLE follows (
    id            BIGSERIAL PRIMARY KEY,
    follower_id   BIGINT NOT NULL REFERENCES users(id),
    followee_id   BIGINT NOT NULL REFERENCES users(id),
    created_at    BIGINT NOT NULL,
    CONSTRAINT uq_follows UNIQUE (follower_id, followee_id)
);
CREATE INDEX idx_follows_followee ON follows(followee_id, created_at DESC);

CREATE TABLE likes (
    id            BIGSERIAL PRIMARY KEY,
    user_id       BIGINT      NOT NULL REFERENCES users(id),
    target_type   VARCHAR(16) NOT NULL,          -- video | comment
    target_id     BIGINT      NOT NULL,
    created_at    BIGINT      NOT NULL,
    CONSTRAINT uq_likes UNIQUE (user_id, target_type, target_id)
);
CREATE INDEX idx_likes_target ON likes(target_type, target_id);

CREATE TABLE favorites (
    id            BIGSERIAL PRIMARY KEY,
    user_id       BIGINT NOT NULL REFERENCES users(id),
    video_id      BIGINT NOT NULL REFERENCES videos(id),
    created_at    BIGINT NOT NULL,
    CONSTRAINT uq_favorites UNIQUE (user_id, video_id)
);

CREATE TABLE comments (
    id            BIGSERIAL PRIMARY KEY,
    video_id      BIGINT      NOT NULL REFERENCES videos(id),
    user_id       BIGINT      NOT NULL REFERENCES users(id),
    parent_id     BIGINT,
    content       TEXT        NOT NULL,
    like_count    BIGINT      NOT NULL DEFAULT 0,
    reply_count   BIGINT      NOT NULL DEFAULT 0,
    status        VARCHAR(16) NOT NULL DEFAULT 'visible',  -- visible | hidden | deleted
    created_at    BIGINT      NOT NULL
);
CREATE INDEX idx_comments_video ON comments(video_id, created_at DESC);
CREATE INDEX idx_comments_parent ON comments(parent_id, created_at);

CREATE TABLE conversations (
    id            BIGSERIAL PRIMARY KEY,
    type          VARCHAR(16) NOT NULL DEFAULT 'dm',   -- dm | group
    created_at    BIGINT      NOT NULL
);

CREATE TABLE conversation_members (
    id               BIGSERIAL PRIMARY KEY,
    conversation_id  BIGINT NOT NULL REFERENCES conversations(id),
    user_id          BIGINT NOT NULL REFERENCES users(id),
    last_read_at     BIGINT NOT NULL DEFAULT 0,
    CONSTRAINT uq_conv_members UNIQUE (conversation_id, user_id)
);
CREATE INDEX idx_conv_members_user ON conversation_members(user_id);

CREATE TABLE messages (
    id               BIGSERIAL PRIMARY KEY,
    conversation_id  BIGINT      NOT NULL REFERENCES conversations(id),
    sender_id        BIGINT      NOT NULL REFERENCES users(id),
    content_type     VARCHAR(16) NOT NULL DEFAULT 'text',  -- text | image | system
    content          TEXT        NOT NULL,
    status           VARCHAR(16) NOT NULL DEFAULT 'sent',  -- sent | delivered | read
    created_at       BIGINT      NOT NULL
);
CREATE INDEX idx_messages_conv ON messages(conversation_id, id DESC);

CREATE TABLE lives (
    id            BIGSERIAL PRIMARY KEY,
    anchor_id     BIGINT      NOT NULL REFERENCES users(id),
    title         VARCHAR(128) NOT NULL DEFAULT '',
    status        VARCHAR(16) NOT NULL DEFAULT 'living',  -- living | ended | banned
    stream_key    VARCHAR(64) NOT NULL,
    viewer_peak   INTEGER     NOT NULL DEFAULT 0,
    started_at    BIGINT      NOT NULL,
    ended_at      BIGINT
);
CREATE INDEX idx_lives_status ON lives(status, started_at DESC);

CREATE TABLE feed_events (
    id            BIGSERIAL PRIMARY KEY,
    user_id       BIGINT      NOT NULL,
    video_id      BIGINT,
    event_type    VARCHAR(24) NOT NULL,  -- impression | play | complete | like | comment | share | follow | unfollow | watch_time_ms
    weight        DOUBLE PRECISION NOT NULL DEFAULT 1.0,
    created_at    BIGINT      NOT NULL
);
CREATE INDEX idx_feed_events_user ON feed_events(user_id, created_at DESC);

CREATE TABLE hashtags (
    id            BIGSERIAL PRIMARY KEY,
    tag           VARCHAR(64) NOT NULL UNIQUE,
    video_count   BIGINT      NOT NULL DEFAULT 0
);

CREATE TABLE video_tags (
    id            BIGSERIAL PRIMARY KEY,
    video_id      BIGINT NOT NULL REFERENCES videos(id),
    hashtag_id    BIGINT NOT NULL REFERENCES hashtags(id),
    CONSTRAINT uq_video_tags UNIQUE (video_id, hashtag_id)
);

CREATE TABLE moderation_reports (
    id            BIGSERIAL PRIMARY KEY,
    reporter_id   BIGINT      NOT NULL REFERENCES users(id),
    target_type   VARCHAR(16) NOT NULL,   -- video | comment | user | live
    target_id     BIGINT      NOT NULL,
    reason        TEXT        NOT NULL,
    status        VARCHAR(16) NOT NULL DEFAULT 'open',  -- open | reviewed | actioned | dismissed
    created_at    BIGINT      NOT NULL
);
CREATE INDEX idx_moderation_reports_status ON moderation_reports(status, created_at);
