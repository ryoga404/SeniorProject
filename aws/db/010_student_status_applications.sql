-- 1. Application types for student status changes
INSERT INTO application_types (type_id, name, current_route_version, has_issuance, enabled) VALUES
  ('leave_of_absence', '休学届', 1, FALSE, TRUE),
  ('return_to_school', '復学届', 1, FALSE, TRUE),
  ('withdrawal',       '退学届', 1, FALSE, TRUE)
ON CONFLICT (type_id) DO NOTHING;

-- 2. Approval route versions (2-step approval)
INSERT INTO approval_route_versions (type_id, route_version, required_steps, effective_from) VALUES
  ('leave_of_absence', 1, 2, '2000-01-01'),
  ('return_to_school', 1, 2, '2000-01-01'),
  ('withdrawal',       1, 2, '2000-01-01')
ON CONFLICT (type_id, route_version) DO NOTHING;

-- 3. Step 1: admin, teacher_senior, teacher (scope='ALL')
INSERT INTO approval_route_steps (type_id, route_version, step, role_id, scope)
SELECT t.type_id, 1, 1, r.role_id, 'ALL'
FROM (VALUES ('leave_of_absence'), ('return_to_school'), ('withdrawal')) AS t(type_id)
CROSS JOIN (VALUES ('admin'), ('teacher_senior'), ('teacher')) AS r(role_id)
ON CONFLICT (type_id, route_version, step, role_id) DO NOTHING;

-- 4. Step 2 (final): admin, teacher_senior (scope='ALL')
INSERT INTO approval_route_steps (type_id, route_version, step, role_id, scope)
SELECT t.type_id, 1, 2, r.role_id, 'ALL'
FROM (VALUES ('leave_of_absence'), ('return_to_school'), ('withdrawal')) AS t(type_id)
CROSS JOIN (VALUES ('admin'), ('teacher_senior')) AS r(role_id)
ON CONFLICT (type_id, route_version, step, role_id) DO NOTHING;

-- 5. Safe backfill for any legacy students missing registration/status rows
INSERT INTO student_registrations (user_id, entered_on)
SELECT s.user_id, TO_CHAR(u.created_at AT TIME ZONE 'Asia/Tokyo', 'YYYY-MM-DD')
FROM students s
JOIN users u ON u.user_id = s.user_id
ON CONFLICT (user_id) DO NOTHING;

INSERT INTO student_status_history (user_id, status, start_date, event_id)
SELECT s.user_id, 'enrolled', TO_CHAR(u.created_at AT TIME ZONE 'Asia/Tokyo', 'YYYY-MM-DD'), 'enrolled'
FROM students s
JOIN users u ON u.user_id = s.user_id
WHERE NOT EXISTS (
  SELECT 1 FROM student_status_history ssh WHERE ssh.user_id = s.user_id
)
ON CONFLICT (user_id, start_date) DO NOTHING;
