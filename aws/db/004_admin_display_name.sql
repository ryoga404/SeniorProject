ALTER TABLE users ADD COLUMN IF NOT EXISTS display_name TEXT NOT NULL DEFAULT '';

UPDATE users
SET display_name = email
WHERE role = 'admin' AND display_name = '';

CREATE TABLE IF NOT EXISTS admin_masters (
  user_id    TEXT PRIMARY KEY REFERENCES users (user_id) ON DELETE CASCADE,
  gender     TEXT NOT NULL DEFAULT '',
  address    TEXT NOT NULL DEFAULT '',
  birth_date TEXT,
  phone1     TEXT NOT NULL DEFAULT '',
  phone2     TEXT NOT NULL DEFAULT ''
);

INSERT INTO admin_masters (user_id)
SELECT user_id FROM users WHERE role = 'admin'
ON CONFLICT (user_id) DO NOTHING;
