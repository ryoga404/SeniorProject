-- Nexus Master Seeds (idempotent, run inside a single transaction for deferred FK)

-- Institutions
INSERT INTO institutions (institution_code, name, enabled, sort_order) VALUES
  ('EDCKCS01', 'KCS北九州情報専門学校', TRUE, 1),
  ('EDCKCS02', 'KCS福岡情報専門学校', TRUE, 2)
ON CONFLICT (institution_code) DO NOTHING;

-- Roles
INSERT INTO roles (role_id, role_name) VALUES
  ('admin', '管理者'),
  ('teacher_senior', '教員（上位）'),
  ('teacher', '教員（通常）'),
  ('teacher_career', '教員（就職）'),
  ('teacher_clerk', '教員（事務）'),
  ('teacher_publicity', '教員（広報）'),
  ('student', '学生')
ON CONFLICT (role_id) DO NOTHING;

-- Student events
INSERT INTO student_events (event_id, content) VALUES
  ('enrolled', '入学'),
  ('transferred_in', '編入'),
  ('leave', '休学'),
  ('return', '復学'),
  ('graduated', '卒業'),
  ('withdrawn', '退学'),
  ('expelled', '除籍'),
  ('transferred_out', '他校転出')
ON CONFLICT (event_id) DO NOTHING;

-- Notification events
INSERT INTO notification_events (event_id, summary, importance) VALUES
  ('timetable_added', '時間割に授業が追加された', 'normal'),
  ('timetable_updated', '時間割の授業が更新された', 'normal'),
  ('chat_message', 'チャットでメッセージが届いた', 'normal'),
  ('class_post_created', 'クラスルームに新しい投稿があった', 'high'),
  ('class_post_edited', 'クラスルームの投稿が編集された', 'normal'),
  ('class_post_comment', '自分の投稿にコメントが付いた', 'normal'),
  ('class_reply_reply', '自分のコメントに返信が付いた', 'normal'),
  ('class_reaction', '自分の投稿・コメントにリアクションが付いた', 'low')
ON CONFLICT (event_id) DO NOTHING;

-- Certificate types
INSERT INTO certificate_types (cert_type_id, name, enabled) VALUES
  ('transcript', '成績証明書', TRUE),
  ('expected_graduation', '卒業見込証明書', TRUE),
  ('graduation', '卒業証明書', TRUE),
  ('recommendation', '推薦書', TRUE)
ON CONFLICT (cert_type_id) DO NOTHING;

-- Application types + v1 approval route versions (circular deferred FK requires transaction)
INSERT INTO application_types (type_id, name, current_route_version, has_issuance, enabled) VALUES
  ('late', '遅刻届', 1, FALSE, TRUE),
  ('absence', '欠席届', 1, FALSE, TRUE),
  ('early_leave', '早退届', 1, FALSE, TRUE),
  ('classroom', '教室使用届', 1, FALSE, TRUE),
  ('certificate', '各種証明書発行届', 1, TRUE, TRUE),
  ('commuting_pass', '学割申請書', 1, TRUE, TRUE),
  ('company_event', '会社説明会・受験希望申込書', 1, FALSE, TRUE),
  ('bicycle', '自転車登録届', 1, FALSE, TRUE),
  ('resume', '履歴書購入申込書', 1, FALSE, TRUE),
  ('name_tag', '在校生名札再発行申込書', 1, TRUE, TRUE),
  ('leave_of_absence', '休学届', 1, FALSE, TRUE),
  ('return_to_school', '復学届', 1, FALSE, TRUE),
  ('withdrawal', '退学届', 1, FALSE, TRUE),
  ('other', 'その他の申請', 1, FALSE, TRUE)
ON CONFLICT (type_id) DO NOTHING;

INSERT INTO approval_route_versions (type_id, route_version, required_steps, effective_from) VALUES
  ('late', 1, 1, '2000-01-01'),
  ('absence', 1, 1, '2000-01-01'),
  ('early_leave', 1, 1, '2000-01-01'),
  ('classroom', 1, 1, '2000-01-01'),
  ('certificate', 1, 1, '2000-01-01'),
  ('commuting_pass', 1, 1, '2000-01-01'),
  ('company_event', 1, 1, '2000-01-01'),
  ('bicycle', 1, 1, '2000-01-01'),
  ('resume', 1, 1, '2000-01-01'),
  ('name_tag', 1, 1, '2000-01-01'),
  ('leave_of_absence', 1, 2, '2000-01-01'),
  ('return_to_school', 1, 2, '2000-01-01'),
  ('withdrawal', 1, 2, '2000-01-01'),
  ('other', 1, 1, '2000-01-01')
ON CONFLICT (type_id, route_version) DO NOTHING;

-- Approval route steps (step 1)
-- Single-step types: admin, teacher_senior, teacher
INSERT INTO approval_route_steps (type_id, route_version, step, role_id, scope)
SELECT t.type_id, 1, 1, r.role_id, 'ALL'
FROM application_types t
CROSS JOIN (VALUES ('admin'), ('teacher_senior'), ('teacher')) AS r(role_id)
ON CONFLICT (type_id, route_version, step, role_id) DO NOTHING;

-- Two-step student status applications: step 2 (final) is admin, teacher_senior
INSERT INTO approval_route_steps (type_id, route_version, step, role_id, scope)
SELECT t.type_id, 1, 2, r.role_id, 'ALL'
FROM (VALUES ('leave_of_absence'), ('return_to_school'), ('withdrawal')) AS t(type_id)
CROSS JOIN (VALUES ('admin'), ('teacher_senior')) AS r(role_id)
ON CONFLICT (type_id, route_version, step, role_id) DO NOTHING;

-- Type-specific roles (matches kApplicationReviewScope)
INSERT INTO approval_route_steps (type_id, route_version, step, role_id, scope) VALUES
  ('certificate', 1, 1, 'teacher_career', 'ALL'),
  ('company_event', 1, 1, 'teacher_career', 'ALL'),
  ('resume', 1, 1, 'teacher_career', 'ALL'),
  ('classroom', 1, 1, 'teacher_clerk', 'ALL'),
  ('classroom', 1, 1, 'teacher_publicity', 'ALL')
ON CONFLICT (type_id, route_version, step, role_id) DO NOTHING;
