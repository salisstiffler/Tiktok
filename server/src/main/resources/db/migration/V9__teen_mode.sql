-- 阶段 7f:青少年模式
-- users 增加 teen_mode(开关)与 teen_mode_pin(SHA-256 hex,4 位数字 PIN)
ALTER TABLE users ADD COLUMN IF NOT EXISTS teen_mode BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE users ADD COLUMN IF NOT EXISTS teen_mode_pin VARCHAR(64);