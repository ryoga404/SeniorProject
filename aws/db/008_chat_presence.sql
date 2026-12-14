CREATE TABLE IF NOT EXISTS chat_user_presence (
  user_id      TEXT PRIMARY KEY REFERENCES users (user_id) ON DELETE CASCADE,
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_chat_user_presence_last_seen
  ON chat_user_presence (last_seen_at);
