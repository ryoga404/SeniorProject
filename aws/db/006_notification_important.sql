-- 006: Add is_important flag on notifications so bulk read-deletion preserves important-tag notices.
ALTER TABLE notifications
  ADD COLUMN IF NOT EXISTS is_important BOOLEAN NOT NULL DEFAULT FALSE;
