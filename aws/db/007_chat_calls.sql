-- Chat voice & video call sessions and participants (LiveKit Cloud + WebSocket signaling).

CREATE TABLE IF NOT EXISTS chat_calls (
  call_id      TEXT PRIMARY KEY,
  room_id      TEXT NOT NULL REFERENCES chat_rooms (room_id) ON DELETE CASCADE,
  kind         TEXT NOT NULL CHECK (kind IN ('audio', 'video')),
  status       TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'ended')),
  started_by   TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  started_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  ended_at     TIMESTAMPTZ,
  ended_reason TEXT CHECK (ended_reason IS NULL OR ended_reason IN ('completed', 'declined', 'cancelled', 'timeout'))
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_chat_calls_one_active_per_room
  ON chat_calls (room_id) WHERE status = 'active';
CREATE INDEX IF NOT EXISTS idx_chat_calls_room_started
  ON chat_calls (room_id, started_at DESC);

CREATE TABLE IF NOT EXISTS chat_call_participants (
  call_id      TEXT NOT NULL REFERENCES chat_calls (call_id) ON DELETE CASCADE,
  user_id      TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  joined_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  left_at      TIMESTAMPTZ,
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (call_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_chat_call_participants_active
  ON chat_call_participants (call_id) WHERE left_at IS NULL;

INSERT INTO notification_events (event_id, summary, importance)
VALUES ('chat_call', 'チャット通話の着信', 'high')
ON CONFLICT (event_id) DO NOTHING;
