-- Nexus PostgreSQL 17 Schema (ER_v6 / SQLite v28 equivalent)
-- Binary payloads (icons, post images, chat attachments, class files) are stored in S3;
-- tables store s3_key references instead of BLOBs.

CREATE EXTENSION IF NOT EXISTS citext;

CREATE TABLE IF NOT EXISTS app_config (
  key        TEXT PRIMARY KEY,
  value      TEXT NOT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================================
-- 1. Courses & Classes
-- ============================================================================

CREATE TABLE IF NOT EXISTS courses (
  course_id TEXT PRIMARY KEY,
  name      TEXT NOT NULL,
  years     INTEGER NOT NULL CHECK (years >= 1)
);

CREATE TABLE IF NOT EXISTS classes (
  class_id     TEXT PRIMARY KEY,
  school_year  INTEGER NOT NULL,
  course_id    TEXT NOT NULL REFERENCES courses (course_id),
  grade        INTEGER NOT NULL CHECK (grade >= 1),
  name         TEXT NOT NULL,
  created_by   TEXT,
  extra_grades TEXT NOT NULL DEFAULT '',
  UNIQUE (school_year, course_id, grade, name)
);
CREATE INDEX IF NOT EXISTS idx_classes_course ON classes (course_id);

-- ============================================================================
-- 2. Users, Masters, Roles, OTP, Emails, Tags, Icons
-- ============================================================================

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

CREATE TABLE IF NOT EXISTS roles (
  role_id   TEXT PRIMARY KEY,
  role_name TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS users (
  user_id           TEXT PRIMARY KEY,
  email             CITEXT NOT NULL UNIQUE,
  password_hash     TEXT NOT NULL,
  role              TEXT NOT NULL CHECK (role IN (
    'admin', 'teacher_senior', 'teacher', 'teacher_career',
    'teacher_clerk', 'teacher_publicity', 'student'
  )),
  display_name      TEXT NOT NULL DEFAULT '',
  institution_code  TEXT NOT NULL REFERENCES institutions (institution_code),
  created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  active_session_id TEXT
);
ALTER TABLE users ADD COLUMN IF NOT EXISTS active_session_id TEXT;
ALTER TABLE users ADD COLUMN IF NOT EXISTS display_name TEXT NOT NULL DEFAULT '';
ALTER TABLE users ADD COLUMN IF NOT EXISTS institution_code TEXT REFERENCES institutions (institution_code);
CREATE INDEX IF NOT EXISTS idx_users_institution ON users (institution_code);

CREATE TABLE IF NOT EXISTS admin_masters (
  user_id    TEXT PRIMARY KEY REFERENCES users (user_id) ON DELETE CASCADE,
  gender     TEXT NOT NULL DEFAULT '',
  address    TEXT NOT NULL DEFAULT '',
  birth_date TEXT,
  phone1     TEXT NOT NULL DEFAULT '',
  phone2     TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS student_masters (
  user_id         TEXT PRIMARY KEY REFERENCES users (user_id) ON DELETE CASCADE,
  last_name       TEXT NOT NULL,
  first_name      TEXT NOT NULL,
  last_name_kana  TEXT NOT NULL DEFAULT '',
  first_name_kana TEXT NOT NULL DEFAULT '',
  gender          TEXT NOT NULL DEFAULT '',
  address         TEXT NOT NULL DEFAULT '',
  birth_date      TEXT,
  school_email1   TEXT NOT NULL DEFAULT '',
  school_email2   TEXT NOT NULL DEFAULT '',
  phone1          TEXT NOT NULL DEFAULT '',
  phone2          TEXT NOT NULL DEFAULT '',
  contact_email   TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS students (
  user_id        TEXT PRIMARY KEY REFERENCES student_masters (user_id) ON DELETE CASCADE,
  last_name      TEXT NOT NULL,
  first_name     TEXT NOT NULL,
  student_number TEXT NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS student_courses (
  user_id    TEXT NOT NULL REFERENCES students (user_id) ON DELETE CASCADE,
  course_id  TEXT NOT NULL REFERENCES courses (course_id) ON DELETE CASCADE,
  sort_order INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (user_id, course_id)
);
CREATE INDEX IF NOT EXISTS idx_student_courses_user
  ON student_courses (user_id, sort_order);

CREATE TABLE IF NOT EXISTS teacher_masters (
  user_id         TEXT PRIMARY KEY REFERENCES users (user_id) ON DELETE CASCADE,
  last_name       TEXT NOT NULL,
  first_name      TEXT NOT NULL,
  last_name_kana  TEXT NOT NULL DEFAULT '',
  first_name_kana TEXT NOT NULL DEFAULT '',
  gender          TEXT NOT NULL DEFAULT '',
  address         TEXT NOT NULL DEFAULT '',
  birth_date      TEXT,
  school_email1   TEXT NOT NULL DEFAULT '',
  phone1          TEXT NOT NULL DEFAULT '',
  phone2          TEXT NOT NULL DEFAULT '',
  contact_email   TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS teachers (
  user_id        TEXT PRIMARY KEY REFERENCES teacher_masters (user_id) ON DELETE CASCADE,
  last_name      TEXT NOT NULL,
  first_name     TEXT NOT NULL,
  teacher_number TEXT NOT NULL UNIQUE,
  retired_on     TEXT
);

CREATE TABLE IF NOT EXISTS teacher_role_grants (
  grant_id        BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  teacher_user_id TEXT NOT NULL REFERENCES teachers (user_id) ON DELETE CASCADE,
  role_id         TEXT NOT NULL REFERENCES roles (role_id),
  target_class_id TEXT REFERENCES classes (class_id) ON DELETE CASCADE,
  start_date      TEXT NOT NULL,
  end_date        TEXT
);
CREATE INDEX IF NOT EXISTS idx_teacher_role_grants_teacher
  ON teacher_role_grants (teacher_user_id, end_date);

CREATE TABLE IF NOT EXISTS one_time_passwords (
  otp_id     BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  password   TEXT NOT NULL,
  issued_at  TIMESTAMPTZ NOT NULL,
  used_at    TIMESTAMPTZ,
  expires_at TIMESTAMPTZ NOT NULL,
  is_used    BOOLEAN NOT NULL DEFAULT FALSE,
  attempts   INTEGER NOT NULL DEFAULT 0,
  user_id    TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_otp_user ON one_time_passwords (user_id);

CREATE TABLE IF NOT EXISTS user_emails (
  email      CITEXT PRIMARY KEY,
  user_id    TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  kind       TEXT NOT NULL CHECK (kind IN ('login', 'school1', 'school2', 'contact')),
  sort_order BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_user_emails_user ON user_emails (user_id, sort_order);

CREATE TABLE IF NOT EXISTS tags (
  tag_id TEXT PRIMARY KEY,
  name   TEXT NOT NULL,
  note   TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS user_tags (
  tag_id  TEXT NOT NULL REFERENCES tags (tag_id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  PRIMARY KEY (tag_id, user_id)
);

CREATE TABLE IF NOT EXISTS user_icons (
  user_id    TEXT PRIMARY KEY REFERENCES users (user_id) ON DELETE CASCADE,
  s3_key     TEXT NOT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================================
-- 3. Student Registration & Affiliation History (ER_v6)
-- ============================================================================

CREATE TABLE IF NOT EXISTS student_events (
  event_id TEXT PRIMARY KEY,
  content  TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS student_registrations (
  user_id        TEXT PRIMARY KEY REFERENCES students (user_id) ON DELETE CASCADE,
  admission_type TEXT NOT NULL DEFAULT 'new' CHECK (admission_type IN ('new', 'transfer')),
  entry_grade    INTEGER NOT NULL DEFAULT 1 CHECK (entry_grade >= 1),
  entered_on     TEXT NOT NULL,
  ended_on       TEXT,
  end_reason     TEXT CHECK (end_reason IS NULL OR end_reason IN ('graduated', 'withdrawn', 'expelled', 'transferred_out'))
);

CREATE TABLE IF NOT EXISTS class_affiliations (
  user_id       TEXT NOT NULL REFERENCES students (user_id) ON DELETE CASCADE,
  class_id      TEXT NOT NULL REFERENCES classes (class_id) ON DELETE CASCADE,
  attendance_no INTEGER,
  start_date    TEXT NOT NULL,
  end_date      TEXT,
  PRIMARY KEY (user_id, class_id, start_date)
);
CREATE INDEX IF NOT EXISTS idx_class_affiliations_class
  ON class_affiliations (class_id, end_date);

CREATE TABLE IF NOT EXISTS student_registration_history (
  history_id   BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  recorded_at  TIMESTAMPTZ NOT NULL,
  effective_on TEXT NOT NULL,
  event_id     TEXT NOT NULL REFERENCES student_events (event_id),
  user_id      TEXT NOT NULL REFERENCES students (user_id) ON DELETE RESTRICT,
  note         TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS idx_student_registration_history_user
  ON student_registration_history (user_id, history_id);

CREATE TABLE IF NOT EXISTS student_status_history (
  user_id    TEXT NOT NULL REFERENCES students (user_id) ON DELETE CASCADE,
  status     TEXT NOT NULL CHECK (status IN ('enrolled', 'on_leave')),
  start_date TEXT NOT NULL,
  end_date   TEXT,
  event_id   TEXT REFERENCES student_events (event_id),
  PRIMARY KEY (user_id, start_date)
);

-- ============================================================================
-- 4. Subjects & Timetable
-- ============================================================================

CREATE TABLE IF NOT EXISTS subjects (
  subject_id      TEXT PRIMARY KEY,
  name            TEXT NOT NULL,
  course_id       TEXT REFERENCES courses (course_id) ON DELETE SET NULL,
  term            TEXT NOT NULL,
  grade           INTEGER NOT NULL,
  department      TEXT NOT NULL DEFAULT '',
  absence_limit   INTEGER,
  credits         INTEGER CHECK (credits IS NULL OR (credits >= 1 AND credits <= 99)),
  teacher_number1 TEXT REFERENCES teachers (teacher_number) ON DELETE SET NULL,
  teacher_number2 TEXT REFERENCES teachers (teacher_number) ON DELETE SET NULL,
  teacher_number3 TEXT REFERENCES teachers (teacher_number) ON DELETE SET NULL
);
ALTER TABLE subjects
  ADD COLUMN IF NOT EXISTS credits INTEGER
  CHECK (credits IS NULL OR (credits >= 1 AND credits <= 99));

CREATE TABLE IF NOT EXISTS timetable_entries (
  class_id     TEXT NOT NULL REFERENCES classes (class_id),
  date         TEXT NOT NULL,
  period       INTEGER NOT NULL CHECK (period >= 1),
  subject_id   TEXT NOT NULL,
  subject_name TEXT NOT NULL,
  teacher      TEXT NOT NULL DEFAULT '',
  room         TEXT NOT NULL DEFAULT '',
  notice       TEXT NOT NULL DEFAULT '',
  is_exam      BOOLEAN NOT NULL DEFAULT FALSE,
  PRIMARY KEY (class_id, date, period)
);
CREATE INDEX IF NOT EXISTS idx_timetable_entries_date ON timetable_entries (date);

CREATE TABLE IF NOT EXISTS student_timetable_entries (
  student_id   TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  class_id     TEXT NOT NULL REFERENCES classes (class_id) ON DELETE CASCADE,
  date         TEXT NOT NULL,
  period       INTEGER NOT NULL CHECK (period >= 1),
  subject_id   TEXT NOT NULL,
  subject_name TEXT NOT NULL,
  teacher      TEXT NOT NULL DEFAULT '',
  room         TEXT NOT NULL DEFAULT '',
  notice       TEXT NOT NULL DEFAULT '',
  is_exam      BOOLEAN NOT NULL DEFAULT FALSE,
  PRIMARY KEY (student_id, class_id, date, period)
);
CREATE INDEX IF NOT EXISTS idx_student_timetable_entries_lookup
  ON student_timetable_entries (student_id, class_id, date);

CREATE TABLE IF NOT EXISTS timetable_events (
  class_id TEXT NOT NULL REFERENCES classes (class_id) ON DELETE CASCADE,
  date     TEXT NOT NULL,
  title    TEXT NOT NULL,
  note     TEXT NOT NULL DEFAULT '',
  PRIMARY KEY (class_id, date)
);
CREATE INDEX IF NOT EXISTS idx_timetable_events_date ON timetable_events (date);

-- ============================================================================
-- 5. ClassRoom (Posts, Replies, Reactions, Recipients, Images, Files, Members)
-- ============================================================================

CREATE TABLE IF NOT EXISTS class_posts (
  post_id     BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  class_id    TEXT NOT NULL REFERENCES classes (class_id),
  author_id   TEXT NOT NULL DEFAULT '',
  author_role TEXT NOT NULL DEFAULT 'student',
  author      TEXT NOT NULL,
  title       TEXT NOT NULL DEFAULT '',
  body        TEXT NOT NULL,
  created_at  TIMESTAMPTZ NOT NULL,
  edited_at   TIMESTAMPTZ,
  tags        TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS idx_class_posts_class ON class_posts (class_id, created_at);

CREATE TABLE IF NOT EXISTS class_post_replies (
  reply_id        BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  post_id         BIGINT NOT NULL REFERENCES class_posts (post_id) ON DELETE CASCADE,
  author_id       TEXT NOT NULL DEFAULT '',
  author_role     TEXT NOT NULL DEFAULT 'student',
  author          TEXT NOT NULL,
  body            TEXT NOT NULL,
  created_at      TIMESTAMPTZ NOT NULL,
  parent_reply_id BIGINT REFERENCES class_post_replies (reply_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_class_post_replies_post ON class_post_replies (post_id, created_at);

CREATE TABLE IF NOT EXISTS class_files (
  file_id       BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  class_id      TEXT NOT NULL REFERENCES classes (class_id),
  uploader_id   TEXT NOT NULL DEFAULT '',
  uploader_role TEXT NOT NULL DEFAULT 'student',
  name          TEXT NOT NULL,
  size          BIGINT NOT NULL CHECK (size >= 0),
  s3_key        TEXT NOT NULL,
  uploader      TEXT NOT NULL,
  uploaded_at   TIMESTAMPTZ NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_class_files_class ON class_files (class_id, uploaded_at);

CREATE TABLE IF NOT EXISTS class_post_recipients (
  post_id    BIGINT NOT NULL REFERENCES class_posts (post_id) ON DELETE CASCADE,
  user_id    TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  sort_order BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL,
  PRIMARY KEY (post_id, user_id)
);

CREATE TABLE IF NOT EXISTS class_post_images (
  image_id   BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  post_id    BIGINT NOT NULL REFERENCES class_posts (post_id) ON DELETE CASCADE,
  mime       TEXT NOT NULL,
  s3_key     TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_class_post_images_post ON class_post_images (post_id, sort_order);

CREATE TABLE IF NOT EXISTS class_post_reactions (
  post_id    BIGINT NOT NULL REFERENCES class_posts (post_id) ON DELETE CASCADE,
  user_id    TEXT NOT NULL,
  emoji      TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (post_id, user_id, emoji)
);

CREATE TABLE IF NOT EXISTS class_reply_reactions (
  reply_id   BIGINT NOT NULL REFERENCES class_post_replies (reply_id) ON DELETE CASCADE,
  user_id    TEXT NOT NULL,
  emoji      TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (reply_id, user_id, emoji)
);

CREATE TABLE IF NOT EXISTS class_members (
  class_id TEXT NOT NULL REFERENCES classes (class_id) ON DELETE CASCADE,
  user_id  TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  added_at TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (class_id, user_id)
);
CREATE INDEX IF NOT EXISTS idx_class_members_user ON class_members (user_id);

CREATE TABLE IF NOT EXISTS class_post_reads (
  post_id BIGINT NOT NULL REFERENCES class_posts (post_id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  read_at TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (post_id, user_id)
);
CREATE INDEX IF NOT EXISTS idx_class_post_reads_post ON class_post_reads (post_id, read_at);

-- ============================================================================
-- 6. Attendance & Grade Records
-- ============================================================================

CREATE TABLE IF NOT EXISTS attendance_records (
  attendance_id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  class_id      TEXT NOT NULL REFERENCES classes (class_id),
  student_id    TEXT NOT NULL REFERENCES users (user_id),
  date          TEXT NOT NULL,
  subject_id    TEXT NOT NULL,
  period        INTEGER NOT NULL CHECK (period >= 0),
  status        TEXT NOT NULL,
  note          TEXT NOT NULL DEFAULT '',
  recorded_by   TEXT NOT NULL REFERENCES users (user_id),
  UNIQUE (class_id, student_id, date, subject_id, period)
);
CREATE INDEX IF NOT EXISTS idx_attendance_student ON attendance_records (student_id, date);

CREATE TABLE IF NOT EXISTS grade_records (
  grade_id    BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  class_id    TEXT NOT NULL REFERENCES classes (class_id),
  student_id  TEXT NOT NULL REFERENCES users (user_id),
  subject_id  TEXT NOT NULL,
  term        TEXT NOT NULL,
  score       INTEGER NOT NULL CHECK (score >= 0 AND score <= 100),
  note        TEXT NOT NULL DEFAULT '',
  recorded_by TEXT NOT NULL REFERENCES users (user_id),
  UNIQUE (class_id, student_id, subject_id, term)
);
CREATE INDEX IF NOT EXISTS idx_grades_student ON grade_records (student_id, subject_id, term);

-- ============================================================================
-- 7. Applications & Multi-step Approval Routes (ER_v6)
-- ============================================================================

CREATE TABLE IF NOT EXISTS application_classrooms (
  classroom_id TEXT PRIMARY KEY,
  name         TEXT NOT NULL UNIQUE,
  enabled      BOOLEAN NOT NULL DEFAULT TRUE,
  created_at   TIMESTAMPTZ NOT NULL,
  created_by   TEXT NOT NULL REFERENCES users (user_id)
);

CREATE TABLE IF NOT EXISTS classroom_blocked_slots (
  slot_id      BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  classroom_id TEXT NOT NULL REFERENCES application_classrooms (classroom_id) ON DELETE CASCADE,
  usage_date   TEXT NOT NULL,
  start_minute INTEGER NOT NULL CHECK (start_minute >= 0 AND start_minute < 1440),
  end_minute   INTEGER NOT NULL CHECK (end_minute > start_minute AND end_minute <= 1440),
  created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by   TEXT NOT NULL REFERENCES users (user_id)
);
CREATE INDEX IF NOT EXISTS idx_classroom_blocked_slots_slot
  ON classroom_blocked_slots (classroom_id, usage_date, start_minute, end_minute);

CREATE TABLE IF NOT EXISTS application_types (
  type_id               TEXT PRIMARY KEY,
  name                  TEXT NOT NULL,
  current_route_version INTEGER NOT NULL DEFAULT 1,
  has_issuance          BOOLEAN NOT NULL DEFAULT FALSE,
  enabled               BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS approval_route_versions (
  type_id        TEXT NOT NULL REFERENCES application_types (type_id),
  route_version  INTEGER NOT NULL CHECK (route_version >= 1),
  required_steps INTEGER NOT NULL DEFAULT 1 CHECK (required_steps >= 0),
  effective_from TEXT NOT NULL,
  PRIMARY KEY (type_id, route_version)
);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'fk_application_types_current_route'
  ) THEN
    ALTER TABLE application_types
      ADD CONSTRAINT fk_application_types_current_route
      FOREIGN KEY (type_id, current_route_version)
      REFERENCES approval_route_versions (type_id, route_version)
      DEFERRABLE INITIALLY DEFERRED;
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS approval_route_steps (
  type_id       TEXT NOT NULL,
  route_version INTEGER NOT NULL,
  step          INTEGER NOT NULL CHECK (step >= 1),
  role_id       TEXT NOT NULL REFERENCES roles (role_id),
  scope         TEXT NOT NULL DEFAULT 'ALL' CHECK (scope IN ('CLASS', 'ALL')),
  PRIMARY KEY (type_id, route_version, step, role_id),
  FOREIGN KEY (type_id, route_version) REFERENCES approval_route_versions (type_id, route_version)
);

CREATE TABLE IF NOT EXISTS applications (
  application_id        TEXT PRIMARY KEY,
  type_id               TEXT NOT NULL REFERENCES application_types (type_id),
  applicant_user_id     TEXT NOT NULL REFERENCES users (user_id),
  class_id              TEXT REFERENCES classes (class_id) ON DELETE SET NULL,
  status                TEXT NOT NULL CHECK (status IN ('draft', 'pending', 'approved', 'rejected', 'withdrawn', 'issued', 'received')),
  approved_steps        INTEGER NOT NULL DEFAULT 0 CHECK (approved_steps >= 0),
  required_steps        INTEGER NOT NULL DEFAULT 1 CHECK (required_steps >= 0),
  route_version         INTEGER NOT NULL DEFAULT 1,
  revision              INTEGER NOT NULL DEFAULT 1,
  origin_application_id TEXT REFERENCES applications (application_id) ON DELETE SET NULL,
  created_at            TIMESTAMPTZ NOT NULL,
  submitted_at          TIMESTAMPTZ,
  updated_at            TIMESTAMPTZ NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_applications_applicant ON applications (applicant_user_id, updated_at);
CREATE INDEX IF NOT EXISTS idx_applications_status ON applications (status, updated_at);

CREATE TABLE IF NOT EXISTS application_approvals (
  application_id    TEXT NOT NULL REFERENCES applications (application_id) ON DELETE CASCADE,
  step              INTEGER NOT NULL CHECK (step >= 1),
  approver_user_id  TEXT NOT NULL REFERENCES users (user_id),
  approved_revision INTEGER NOT NULL,
  approved_at       TIMESTAMPTZ NOT NULL,
  comment           TEXT NOT NULL DEFAULT '',
  PRIMARY KEY (application_id, step)
);

CREATE TABLE IF NOT EXISTS application_history (
  history_id     BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  application_id TEXT NOT NULL REFERENCES applications (application_id),
  action         TEXT NOT NULL CHECK (action IN ('submit', 'edit', 'withdraw', 'approve', 'reject', 'issue', 'receive')),
  actor_user_id  TEXT NOT NULL,
  step           INTEGER,
  revision       INTEGER NOT NULL,
  comment        TEXT NOT NULL DEFAULT '',
  recorded_at    TIMESTAMPTZ NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_application_history_application
  ON application_history (application_id, history_id);

CREATE TABLE IF NOT EXISTS application_attachments (
  application_id TEXT NOT NULL REFERENCES applications (application_id) ON DELETE CASCADE,
  attachment_id  INTEGER NOT NULL,
  file_name      TEXT NOT NULL,
  storage_path   TEXT NOT NULL,
  registered_at  TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (application_id, attachment_id)
);

CREATE TABLE IF NOT EXISTS application_extra_fields (
  application_id TEXT NOT NULL REFERENCES applications (application_id) ON DELETE CASCADE,
  field_key      TEXT NOT NULL,
  field_value    TEXT NOT NULL DEFAULT '',
  sort_order     BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL,
  PRIMARY KEY (application_id, field_key)
);

CREATE TABLE IF NOT EXISTS attendance_notices (
  application_id  TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  notice_kind     TEXT NOT NULL CHECK (notice_kind IN ('absence', 'late', 'early_leave')),
  target_date     TEXT,
  notice_time     TEXT,
  reason_category TEXT,
  reason_detail   TEXT
);

CREATE TABLE IF NOT EXISTS classroom_requests (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  job_number     TEXT,
  company_name   TEXT,
  usage_date     TEXT,
  start_minute   INTEGER,
  end_minute     INTEGER,
  activity       TEXT,
  software       TEXT,
  classroom_id   TEXT REFERENCES application_classrooms (classroom_id)
);
CREATE INDEX IF NOT EXISTS idx_classroom_requests_slot
  ON classroom_requests (classroom_id, usage_date);

CREATE TABLE IF NOT EXISTS certificate_types (
  cert_type_id TEXT PRIMARY KEY,
  name         TEXT NOT NULL,
  enabled      BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS certificate_requests (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  job_number     TEXT,
  company_name   TEXT,
  notes          TEXT
);

CREATE TABLE IF NOT EXISTS certificate_request_items (
  application_id TEXT NOT NULL REFERENCES applications (application_id) ON DELETE CASCADE,
  cert_type_id   TEXT NOT NULL REFERENCES certificate_types (cert_type_id),
  copies         INTEGER NOT NULL DEFAULT 1 CHECK (copies >= 1),
  issued_at      TIMESTAMPTZ,
  PRIMARY KEY (application_id, cert_type_id)
);

CREATE TABLE IF NOT EXISTS student_discount_requests (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  ticket_type    TEXT,
  route          TEXT,
  period_start   TEXT,
  period_end     TEXT,
  ticket_count   TEXT,
  purpose        TEXT
);

CREATE TABLE IF NOT EXISTS commuter_pass_requests (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  route          TEXT,
  period         TEXT,
  pass_kind      TEXT
);

CREATE TABLE IF NOT EXISTS company_event_requests (
  application_id  TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  job_number      TEXT,
  company_name    TEXT,
  desired_job     TEXT,
  desired_content TEXT,
  event_date      TEXT,
  documents       TEXT,
  notes           TEXT
);

CREATE TABLE IF NOT EXISTS bicycle_registrations (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  model_color    TEXT,
  parking_place  TEXT,
  anti_theft_no  TEXT
);

CREATE TABLE IF NOT EXISTS name_tag_reissue_requests (
  application_id TEXT PRIMARY KEY REFERENCES applications (application_id) ON DELETE CASCADE,
  reason         TEXT,
  copies         TEXT,
  changes        TEXT
);

-- ============================================================================
-- 8. Notifications
-- ============================================================================

CREATE TABLE IF NOT EXISTS notification_events (
  event_id   TEXT PRIMARY KEY,
  summary    TEXT NOT NULL,
  importance TEXT NOT NULL DEFAULT 'normal' CHECK (importance IN ('high', 'normal', 'low'))
);

CREATE TABLE IF NOT EXISTS notifications (
  notification_id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  management_no   TEXT,
  user_id         TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  from_user_id    TEXT REFERENCES users (user_id) ON DELETE SET NULL,
  class_id        TEXT,
  event_id        TEXT REFERENCES notification_events (event_id),
  application_id  TEXT REFERENCES applications (application_id) ON DELETE SET NULL,
  kind            TEXT NOT NULL,
  title           TEXT NOT NULL,
  body            TEXT NOT NULL,
  created_at      TIMESTAMPTZ NOT NULL,
  read_at         TIMESTAMPTZ,
  delivered_at    TIMESTAMPTZ,
  ref_id          TEXT,
  is_important    BOOLEAN NOT NULL DEFAULT FALSE
);
ALTER TABLE notifications
  ADD COLUMN IF NOT EXISTS is_important BOOLEAN NOT NULL DEFAULT FALSE;
CREATE INDEX IF NOT EXISTS idx_notifications_user ON notifications (user_id, created_at);

-- ============================================================================
-- 9. Chat
-- ============================================================================

CREATE TABLE IF NOT EXISTS chat_rooms (
  room_id             TEXT PRIMARY KEY,
  kind                TEXT NOT NULL DEFAULT 'direct' CHECK (kind IN ('direct', 'group')),
  name                TEXT NOT NULL DEFAULT '',
  dm_key              TEXT,
  created_by          TEXT,
  created_from_tag_id TEXT REFERENCES tags (tag_id) ON DELETE SET NULL,
  created_at          TIMESTAMPTZ NOT NULL,
  last_message_id     BIGINT,
  last_message_at     TIMESTAMPTZ,
  archived_at         TIMESTAMPTZ
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_chat_rooms_dm_key
  ON chat_rooms (dm_key) WHERE dm_key IS NOT NULL;

CREATE TABLE IF NOT EXISTS chat_room_icons (
  room_id    TEXT PRIMARY KEY REFERENCES chat_rooms (room_id) ON DELETE CASCADE,
  s3_key     TEXT NOT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS chat_room_members (
  room_id                  TEXT NOT NULL REFERENCES chat_rooms (room_id) ON DELETE CASCADE,
  user_id                  TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  role                     TEXT NOT NULL DEFAULT 'member' CHECK (role IN ('admin', 'member')),
  joined_at                TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  left_at                  TIMESTAMPTZ,
  last_read_message_id     BIGINT NOT NULL DEFAULT 0,
  hidden_before_message_id BIGINT NOT NULL DEFAULT 0,
  muted                    BOOLEAN NOT NULL DEFAULT FALSE,
  sort_order               BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL,
  PRIMARY KEY (room_id, user_id)
);
ALTER TABLE chat_room_members
  ADD COLUMN IF NOT EXISTS hidden_before_message_id BIGINT NOT NULL DEFAULT 0;
CREATE INDEX IF NOT EXISTS idx_chat_room_members_user ON chat_room_members (user_id);

CREATE TABLE IF NOT EXISTS chat_messages (
  message_id          BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  room_id             TEXT NOT NULL REFERENCES chat_rooms (room_id) ON DELETE CASCADE,
  sender_id           TEXT NOT NULL REFERENCES users (user_id) ON DELETE CASCADE,
  message_type        TEXT NOT NULL DEFAULT 'text' CHECK (message_type IN ('text', 'file', 'system')),
  body                TEXT,
  reply_to_message_id BIGINT REFERENCES chat_messages (message_id) ON DELETE SET NULL,
  client_message_id   TEXT,
  sent_at             TIMESTAMPTZ NOT NULL,
  edited_at           TIMESTAMPTZ,
  deleted_at          TIMESTAMPTZ,
  has_image           BOOLEAN NOT NULL DEFAULT FALSE,
  file_name           TEXT,
  file_size           BIGINT NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_chat_messages_room ON chat_messages (room_id, message_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_chat_messages_client
  ON chat_messages (sender_id, client_message_id) WHERE client_message_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS chat_attachments (
  attachment_id    BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  message_id       BIGINT NOT NULL REFERENCES chat_messages (message_id) ON DELETE CASCADE,
  file_name        TEXT NOT NULL,
  mime             TEXT NOT NULL,
  size             BIGINT NOT NULL CHECK (size >= 0),
  s3_key           TEXT NOT NULL,
  thumbnail_s3_key TEXT,
  duration_seconds INTEGER,
  scan_status      TEXT NOT NULL DEFAULT 'pending' CHECK (scan_status IN ('pending', 'clean', 'infected')),
  created_at       TIMESTAMPTZ NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_chat_attachments_message ON chat_attachments (message_id);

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

CREATE TABLE IF NOT EXISTS chat_user_presence (
  user_id      TEXT PRIMARY KEY REFERENCES users (user_id) ON DELETE CASCADE,
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_chat_user_presence_last_seen
  ON chat_user_presence (last_seen_at);

-- ============================================================================
-- 10. Audit Logs (Append-only)
-- ============================================================================

CREATE TABLE IF NOT EXISTS audit_logs (
  log_id        BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  occurred_at   TIMESTAMPTZ NOT NULL,
  source        TEXT NOT NULL CHECK (source IN ('student_server', 'teacher_server', 'admin')),
  actor_user_id TEXT,
  actor_kind    TEXT CHECK (actor_kind IS NULL OR actor_kind IN ('student', 'teacher', 'system')),
  device_id     TEXT,
  client_ip     TEXT,
  operation     TEXT NOT NULL,
  target_kind   TEXT,
  target_id     TEXT,
  result        TEXT NOT NULL CHECK (result IN ('success', 'failure')),
  changes       TEXT,
  request_id    TEXT,
  prev_hash     TEXT,
  log_hash      TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_audit_logs_time ON audit_logs (occurred_at);
CREATE INDEX IF NOT EXISTS idx_audit_logs_actor ON audit_logs (actor_user_id, occurred_at);
