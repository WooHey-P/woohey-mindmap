-- 4단계: 이메일 코드 로그인 → 제공자 로그인(Google·Apple…). 계정 = (provider, subject), 이메일은 표시용
-- users에서 email NOT NULL UNIQUE를 빼려면 다시 만들어야 한다(SQLite). 다른 표에 FK가 없어 id만 옮기면 된다
CREATE TABLE users_new (id TEXT PRIMARY KEY, created_at INTEGER NOT NULL);
INSERT INTO users_new (id, created_at) SELECT id, created_at FROM users;
DROP TABLE users;
ALTER TABLE users_new RENAME TO users;
DROP TABLE codes;
-- secret = 계정 삭제 때 취소할 제공자 토큰(AES-GCM 암호문)
CREATE TABLE identities (provider TEXT NOT NULL, subject TEXT NOT NULL, user_id TEXT NOT NULL, email TEXT, name TEXT, secret TEXT, created_at INTEGER NOT NULL, used_at INTEGER NOT NULL, revoked_at INTEGER, PRIMARY KEY (provider, subject));
CREATE INDEX identities_user ON identities(user_id);
-- 로그인 시작~콜백(10분, 1회). hash = sha256(state)
CREATE TABLE auth_states (hash TEXT PRIMARY KEY, provider TEXT NOT NULL, client TEXT NOT NULL, challenge TEXT NOT NULL, verifier TEXT, nonce TEXT NOT NULL, exp INTEGER NOT NULL);
-- 콜백~앱 교환(2분, 1회). challenge = 앱 verifier의 S256
CREATE TABLE handoffs (hash TEXT PRIMARY KEY, user_id TEXT NOT NULL, challenge TEXT NOT NULL, provider TEXT NOT NULL, exp INTEGER NOT NULL);
CREATE INDEX handoffs_user ON handoffs(user_id);
-- 계정 삭제 뒤 제공자 토큰 취소 대기열(암호문 그대로). 5회 실패하면 failed_at
CREATE TABLE revokes (id TEXT PRIMARY KEY, provider TEXT NOT NULL, secret TEXT NOT NULL, attempts INTEGER NOT NULL, next_at INTEGER NOT NULL, failed_at INTEGER);
