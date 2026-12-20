-- 클라우드 저장 1단계: 계정(이메일 코드)·세션·맵. 삭제는 FK에 기대지 않고 명시적으로 한다
CREATE TABLE users (id TEXT PRIMARY KEY, email TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL);
CREATE TABLE codes (email TEXT PRIMARY KEY, hash TEXT NOT NULL, expires_at INTEGER NOT NULL, attempts INTEGER NOT NULL);
CREATE TABLE sessions (hash TEXT PRIMARY KEY, user_id TEXT NOT NULL, created_at INTEGER NOT NULL, used_at INTEGER NOT NULL);
CREATE INDEX sessions_user ON sessions(user_id);
-- obj = 지금 rev의 R2 키(쓰기마다 새 키)
CREATE TABLE maps (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, name TEXT NOT NULL, rev INTEGER NOT NULL, obj TEXT NOT NULL, size INTEGER NOT NULL, updated_at INTEGER NOT NULL, UNIQUE (user_id, name));
CREATE TABLE limits (key TEXT PRIMARY KEY, window_start INTEGER NOT NULL, n INTEGER NOT NULL);
-- 지울 R2 접두사(맵·계정 삭제 뒤 정리, 실패하면 남아 다음에 다시)
CREATE TABLE purge (prefix TEXT PRIMARY KEY, at INTEGER NOT NULL);
