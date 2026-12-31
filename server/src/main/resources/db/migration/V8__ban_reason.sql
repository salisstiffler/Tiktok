-- V8__ban_reason.sql — 账号封禁:封禁原因字段(users.status 已有 active|banned|deleted)
ALTER TABLE users ADD COLUMN ban_reason TEXT;