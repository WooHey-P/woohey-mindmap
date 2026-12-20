-- 3단계 실시간: WebSocket 입장권(1회용, 해시 저장, 30초), 맵의 마지막 실시간 저장 표식(live = '<epoch>:<seq>')
CREATE TABLE tickets (hash TEXT PRIMARY KEY, map_id TEXT NOT NULL, user_id TEXT NOT NULL, session TEXT NOT NULL, exp INTEGER NOT NULL);
CREATE INDEX tickets_user ON tickets(user_id);
ALTER TABLE maps ADD COLUMN live TEXT;
