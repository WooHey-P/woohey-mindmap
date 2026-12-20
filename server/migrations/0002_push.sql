-- 2단계 마감일 푸시: 맵 저장과 같은 확정으로 만드는 마감 색인, 기기(FCM 토큰)·기기별 발송 기록
-- idx: 색인 상태(NULL = 아직, ok, none = .whmind 아님, failed = 읽지 못함)
ALTER TABLE maps ADD COLUMN idx TEXT;
CREATE TABLE deadlines (map_id TEXT NOT NULL, node_id TEXT NOT NULL, user_id TEXT NOT NULL, title TEXT NOT NULL, due TEXT NOT NULL, PRIMARY KEY (map_id, node_id));
CREATE INDEX deadlines_user ON deadlines(user_id, due);
-- session = 등록한 세션 해시(로그아웃·만료와 함께 사라진다)
CREATE TABLE devices (token TEXT PRIMARY KEY, user_id TEXT NOT NULL, session TEXT NOT NULL, platform TEXT NOT NULL, tz TEXT NOT NULL, created_at INTEGER NOT NULL, seen_at INTEGER NOT NULL);
CREATE INDEX devices_user ON devices(user_id);
CREATE INDEX devices_session ON devices(session);
-- 기기별·마감별 발송. state: claimed(선점, next_at 이후 다시 선점 가능) · sent · dead
CREATE TABLE sends (token TEXT NOT NULL, map_id TEXT NOT NULL, node_id TEXT NOT NULL, due TEXT NOT NULL, kind TEXT NOT NULL, state TEXT NOT NULL, next_at INTEGER NOT NULL, attempts INTEGER NOT NULL, at INTEGER NOT NULL, PRIMARY KEY (token, map_id, node_id, due, kind));
CREATE INDEX sends_map ON sends(map_id);
-- cron이 나눠 처리할 때 이어 갈 자리
CREATE TABLE cron_state (key TEXT PRIMARY KEY, value TEXT NOT NULL);
