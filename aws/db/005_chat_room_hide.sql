ALTER TABLE chat_room_members
  ADD COLUMN IF NOT EXISTS hidden_before_message_id BIGINT NOT NULL DEFAULT 0;
