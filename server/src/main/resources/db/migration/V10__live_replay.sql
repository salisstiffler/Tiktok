-- 阶段 8d:直播回放(下播后由服务端录制拉流生成,存 S3,URL 记录于此)
ALTER TABLE lives ADD COLUMN IF NOT EXISTS replay_url VARCHAR(512);