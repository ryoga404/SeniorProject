-- Nexus PostgreSQL 17 Triggers (ER_v6 / SQLite v28 equivalent)

-- ============================================================================
-- 1. Append-only enforcement (application_history, student_registration_history, audit_logs)
-- ============================================================================

CREATE OR REPLACE FUNCTION fn_reject_append_only_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION '% is append-only', TG_TABLE_NAME;
END;
$$;

DROP TRIGGER IF EXISTS trg_application_history_append_only ON application_history;
CREATE TRIGGER trg_application_history_append_only
BEFORE UPDATE OR DELETE ON application_history
FOR EACH ROW EXECUTE FUNCTION fn_reject_append_only_mutation();

DROP TRIGGER IF EXISTS trg_student_registration_history_append_only ON student_registration_history;
CREATE TRIGGER trg_student_registration_history_append_only
BEFORE UPDATE OR DELETE ON student_registration_history
FOR EACH ROW EXECUTE FUNCTION fn_reject_append_only_mutation();

DROP TRIGGER IF EXISTS trg_audit_logs_append_only ON audit_logs;
CREATE TRIGGER trg_audit_logs_append_only
BEFORE UPDATE OR DELETE ON audit_logs
FOR EACH ROW EXECUTE FUNCTION fn_reject_append_only_mutation();

-- ============================================================================
-- 2. Teacher role grant auto-sync
-- ============================================================================

CREATE OR REPLACE FUNCTION fn_teachers_grant_role()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  INSERT INTO teacher_role_grants (teacher_user_id, role_id, start_date)
  SELECT NEW.user_id, u.role, TO_CHAR(u.created_at AT TIME ZONE 'Asia/Tokyo', 'YYYY-MM-DD')
  FROM users u
  WHERE u.user_id = NEW.user_id AND u.role LIKE 'teacher%';
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_teachers_grant_role ON teachers;
CREATE TRIGGER trg_teachers_grant_role
AFTER INSERT ON teachers
FOR EACH ROW EXECUTE FUNCTION fn_teachers_grant_role();

CREATE OR REPLACE FUNCTION fn_users_role_changed()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
  today_jst TEXT := TO_CHAR(CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Tokyo', 'YYYY-MM-DD');
BEGIN
  UPDATE teacher_role_grants
  SET end_date = today_jst
  WHERE teacher_user_id = NEW.user_id AND end_date IS NULL;

  INSERT INTO teacher_role_grants (teacher_user_id, role_id, start_date)
  SELECT NEW.user_id, NEW.role, today_jst
  FROM teachers t
  WHERE t.user_id = NEW.user_id AND NEW.role LIKE 'teacher%';

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_users_role_changed ON users;
CREATE TRIGGER trg_users_role_changed
AFTER UPDATE OF role ON users
FOR EACH ROW
WHEN (OLD.role IS DISTINCT FROM NEW.role)
EXECUTE FUNCTION fn_users_role_changed();

-- ============================================================================
-- 3. Student registration & history auto-creation
-- ============================================================================

CREATE OR REPLACE FUNCTION fn_students_register()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  INSERT INTO student_registrations (user_id, entered_on)
  SELECT NEW.user_id, TO_CHAR(u.created_at AT TIME ZONE 'Asia/Tokyo', 'YYYY-MM-DD')
  FROM users u WHERE u.user_id = NEW.user_id
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO student_registration_history (recorded_at, effective_on, event_id, user_id)
  SELECT u.created_at, TO_CHAR(u.created_at AT TIME ZONE 'Asia/Tokyo', 'YYYY-MM-DD'), 'enrolled', NEW.user_id
  FROM users u WHERE u.user_id = NEW.user_id;

  INSERT INTO student_status_history (user_id, status, start_date, event_id)
  SELECT NEW.user_id, 'enrolled', TO_CHAR(u.created_at AT TIME ZONE 'Asia/Tokyo', 'YYYY-MM-DD'), 'enrolled'
  FROM users u WHERE u.user_id = NEW.user_id
  ON CONFLICT (user_id, start_date) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_students_register ON students;
CREATE TRIGGER trg_students_register
AFTER INSERT ON students
FOR EACH ROW EXECUTE FUNCTION fn_students_register();

-- ============================================================================
-- 4. Class membership -> Student affiliation auto-sync
-- ============================================================================

CREATE OR REPLACE FUNCTION fn_class_members_affiliate()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM students WHERE user_id = NEW.user_id) THEN
    INSERT INTO class_affiliations (user_id, class_id, start_date)
    VALUES (
      NEW.user_id,
      NEW.class_id,
      TO_CHAR(NEW.added_at AT TIME ZONE 'Asia/Tokyo', 'YYYY-MM-DD')
    )
    ON CONFLICT (user_id, class_id, start_date) DO NOTHING;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_class_members_affiliate ON class_members;
CREATE TRIGGER trg_class_members_affiliate
AFTER INSERT ON class_members
FOR EACH ROW EXECUTE FUNCTION fn_class_members_affiliate();

CREATE OR REPLACE FUNCTION fn_class_members_leave()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM students WHERE user_id = OLD.user_id) THEN
    UPDATE class_affiliations
    SET end_date = TO_CHAR(CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Tokyo', 'YYYY-MM-DD')
    WHERE user_id = OLD.user_id
      AND class_id = OLD.class_id
      AND end_date IS NULL;
  END IF;
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS trg_class_members_leave ON class_members;
CREATE TRIGGER trg_class_members_leave
AFTER DELETE ON class_members
FOR EACH ROW EXECUTE FUNCTION fn_class_members_leave();
