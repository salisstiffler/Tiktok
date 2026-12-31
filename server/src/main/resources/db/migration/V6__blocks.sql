-- 阶段 7b:用户拉黑(双向可见性拦截)
-- blocker_id 拉黑了 blocked_id;拉黑后:
-- 1) 双方主页互相标记不可见 2) feed/搜索过滤对方内容 3) 私信拒绝新建会话与发送
CREATE TABLE IF NOT EXISTS user_blocks (
    id          BIGSERIAL PRIMARY KEY,
    blocker_id  BIGINT NOT NULL REFERENCES users(id),
    blocked_id  BIGINT NOT NULL REFERENCES users(id),
    created_at  BIGINT NOT NULL,
    CONSTRAINT uq_user_blocks UNIQUE (blocker_id, blocked_id)
);

CREATE INDEX IF NOT EXISTS idx_user_blocks_blocker ON user_blocks (blocker_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked ON user_blocks (blocked_id);