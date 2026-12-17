CREATE TABLE IF NOT EXISTS institutions (
  institution_code TEXT PRIMARY KEY,
  name             TEXT NOT NULL,
  enabled          BOOLEAN NOT NULL DEFAULT TRUE,
  sort_order       INTEGER NOT NULL DEFAULT 0,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (
    institution_code = UPPER(TRIM(institution_code))
    AND institution_code ~ '^[A-Z0-9]+$'
  )
);

INSERT INTO institutions (institution_code, name, enabled, sort_order) VALUES
  ('EDCKCS01', 'KCS北九州情報専門学校', TRUE, 1),
  ('EDCKCS02', 'KCS福岡情報専門学校', TRUE, 2)
ON CONFLICT (institution_code) DO NOTHING;

ALTER TABLE users
  ADD COLUMN IF NOT EXISTS institution_code TEXT REFERENCES institutions (institution_code);

UPDATE users
SET institution_code = 'EDCKCS01'
WHERE institution_code IS NULL;

ALTER TABLE users
  ALTER COLUMN institution_code SET NOT NULL;

CREATE INDEX IF NOT EXISTS idx_users_institution ON users (institution_code);
