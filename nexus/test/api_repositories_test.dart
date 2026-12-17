import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus/api/api_academic_config_store.dart';
import 'package:nexus/api/api_application_repository.dart';
import 'package:nexus/api/api_attendance_config_store.dart';
import 'package:nexus/api/api_auth_repository.dart';
import 'package:nexus/api/api_chat_repository.dart';
import 'package:nexus/api/api_class_repository.dart';
import 'package:nexus/api/api_class_room_repository.dart';
import 'package:nexus/api/api_client.dart';
import 'package:nexus/api/api_notification_repository.dart';
import 'package:nexus/api/api_records_repository.dart';
import 'package:nexus/api/api_subject_repository.dart';
import 'package:nexus/api/api_timetable_repository.dart';
import 'package:nexus/api/api_timetable_period_config_store.dart';
import 'package:nexus/features/application/application.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/chat/chat.dart';
import 'package:nexus/features/notification/app_notification.dart';
import 'package:nexus/features/records/attendance_rules.dart';
import 'package:nexus/features/records/records.dart';
import 'package:nexus/features/records/records_repository.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:nexus/features/settings/academic_config.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:nexus/features/timetable/timetable_entry.dart';
import 'package:nexus/features/timetable/timetable_period_config.dart';
import 'package:nexus/features/timetable/timetable_repository.dart';

http.Response _jsonResponse(Object body, [int status = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  group('ApiClient', () {
    test('attaches Bearer token and retries once on 503', () async {
      var attempts = 0;
      String? capturedAuth;
      final mock = MockClient((request) async {
        attempts++;
        capturedAuth = request.headers['authorization'];
        if (attempts == 1) {
          return _jsonResponse({'code': 'RESUMING', 'message': 'booting'}, 503);
        }
        return _jsonResponse({'ok': true});
      });

      final client = ApiClient(
        baseUrl: 'https://example.test/',
        httpClient: mock,
      )..setToken('jwt-token-123');

      final res = await client.getJson('/health');
      expect(res['ok'], isTrue);
      expect(attempts, 2);
      expect(capturedAuth, 'Bearer jwt-token-123');
    });

    test('throws S3_UPLOAD_FAILED on non-2xx (e.g. 307 redirect)', () async {
      final mock = MockClient((_) async => http.Response('', 307));
      final client = ApiClient(
        baseUrl: 'https://example.test',
        httpClient: mock,
      );

      await expectLater(
        () => client.uploadBytesToPresignedUrl(
          'https://bucket.s3.amazonaws.com/key',
          Uint8List.fromList([1, 2, 3]),
          contentType: 'image/png',
        ),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 307)
              .having((e) => e.code, 'code', 'S3_UPLOAD_FAILED'),
        ),
      );
    });

    test('formats and parses dates consistently', () {
      final date = DateTime(2026, 4, 9);
      expect(formatApiDate(date), '2026-04-09');
      expect(parseApiDate('2026-04-09'), date);
      expect(parseApiDateTime('2026-04-09T00:00:00Z').isUtc, isFalse);
    });

    test('triggers onSessionInvalid on 401 SESSION_REPLACED only when authenticated', () async {
      final events = <String>[];
      final mock = MockClient(
        (_) async => _jsonResponse({
          'code': 'SESSION_REPLACED',
          'message': '別の端末でログインされたため、ログアウトしました',
        }, 401),
      );

      final client = ApiClient(
        baseUrl: 'https://example.test',
        httpClient: mock,
      )..onSessionInvalid = (code, msg) => events.add('$code:$msg');

      // Without token: should NOT fire onSessionInvalid
      await expectLater(
        client.getJson('/courses'),
        throwsA(isA<ApiException>()),
      );
      expect(events, isEmpty);

      // With token: fires onSessionInvalid and ApiAuthRepository maps to InvalidCredentialsException
      client.setToken('old-jwt');
      final auth = ApiAuthRepository(client);
      await expectLater(
        () => auth.profile('u1'),
        throwsA(isA<InvalidCredentialsException>()),
      );
      expect(events, ['SESSION_REPLACED:別の端末でログインされたため、ログアウトしました']);
    });

    test('triggers onSessionInvalid on 401 ACCOUNT_INACTIVE and maps login error and enrollmentStatus', () async {
      final events = <String>[];
      final mock = MockClient((request) async {
        if (request.url.path == '/auth/otp/verify') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['email'] == 'withdrawn@example.com') {
            return _jsonResponse({
              'code': 'ACCOUNT_INACTIVE',
              'message': 'このアカウントは利用できません',
            }, 401);
          }
          return _jsonResponse({
            'token': 'on-leave-jwt',
            'user': {
              'id': 'stu-leave',
              'email': 'leave@example.com',
              'role': 'student',
              'displayName': '休学 花子',
              'number': 'S002',
              'enrollmentStatus': 'on_leave',
            },
          });
        }
        return _jsonResponse({
          'code': 'ACCOUNT_INACTIVE',
          'message': 'このアカウントは利用できません',
        }, 401);
      });

      final client = ApiClient(
        baseUrl: 'https://example.test',
        httpClient: mock,
      )..onSessionInvalid = (code, msg) => events.add('$code:$msg');

      final auth = ApiAuthRepository(client);
      await expectLater(
        () => auth.verifyLoginCode(
          email: 'withdrawn@example.com',
          code: '123456',
        ),
        throwsA(
          isA<AuthException>().having(
            (e) => e.message,
            'message',
            'このアカウントは利用できません',
          ),
        ),
      );
      expect(events, isEmpty);

      final onLeaveUser = await auth.verifyLoginCode(
        email: 'leave@example.com',
        code: '123456',
      );
      expect(onLeaveUser.enrollmentStatus, 'on_leave');
      expect(onLeaveUser.isOnLeave, isTrue);
      expect(onLeaveUser.enrollmentStatusLabel, '休学中');

      client.setToken('withdrawn-jwt');
      await expectLater(
        () => auth.profile('stu-withdrawn'),
        throwsA(isA<AuthException>()),
      );
      expect(events, ['ACCOUNT_INACTIVE:このアカウントは利用できません']);
    });
  });

  group('ApiAuthRepository', () {
    test('stores issued JWT token on initial admin creation', () async {
      String? persistedToken;
      final mock = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/auth/initial-admin');
        expect(jsonDecode(request.body)['displayName'], '管理者 太郎');
        expect(jsonDecode(request.body)['address'], '東京都千代田区1-2-3');
        expect(jsonDecode(request.body)['phone2'], '09012345678');
        return _jsonResponse({
          'token': 'issued-jwt-abc',
          'user': {
            'id': 'user-1',
            'email': 'admin@example.com',
            'role': 'admin',
            'displayName': '管理者 太郎',
            'number': null,
          },
        }, 201);
      });
      final client = ApiClient(
        baseUrl: 'https://example.test',
        httpClient: mock,
      );
      final repo = ApiAuthRepository(
        client,
        onTokenIssued: (t) async => persistedToken = t,
      );

      final user = await repo.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password123',
        displayName: '管理者 太郎',
        address: '東京都千代田区1-2-3',
        phone2: '09012345678',
      );
      expect(user.id, 'user-1');
      expect(user.role, UserRole.admin);
      expect(user.displayName, '管理者 太郎');
      expect(client.token, 'issued-jwt-abc');
      expect(persistedToken, 'issued-jwt-abc');
    });

    test('maps auth errors and uploads/downloads user icons via S3', () async {
      final steps = <String>[];
      final mock = MockClient((request) async {
        steps.add('${request.method} ${request.url.host}${request.url.path}');
        if (request.url.path == '/auth/otp/issue') {
          return _jsonResponse({
            'code': 'OTP_TOO_SOON',
            'message': 'wait',
            'details': {'waitSeconds': 12},
          }, 429);
        }
        if (request.url.path == '/users/u1/icon/presign') {
          return _jsonResponse({
            'uploadUrl': 'https://bucket.s3.ap-southeast-2.amazonaws.com/icons/users/u1.png',
            's3Key': 'icons/users/u1.png',
          });
        }
        if (request.url.host == 'bucket.s3.ap-southeast-2.amazonaws.com' &&
            request.method == 'PUT') {
          expect(request.headers['content-type'], 'image/png');
          return http.Response('', 200);
        }
        if (request.url.path == '/users/u1/icon' && request.method == 'PUT') {
          return _jsonResponse({'ok': true});
        }
        if (request.url.path == '/users/u1/icon' && request.method == 'GET') {
          return _jsonResponse({
            'downloadUrl': 'https://bucket.s3.ap-southeast-2.amazonaws.com/icons/users/u1.png',
          });
        }
        if (request.url.host == 'bucket.s3.ap-southeast-2.amazonaws.com' &&
            request.method == 'GET') {
          return http.Response.bytes([9, 8, 7], 200);
        }
        return _jsonResponse({
          'code': 'DUPLICATE_EMAIL',
          'message': 'dup',
          'details': {'email': 'a@b.c'},
        }, 409);
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mock,
      );
      final repo = ApiAuthRepository(client);

      await expectLater(
        () => repo.issueLoginCode(email: 'a@b.c', kind: EmailKind.login),
        throwsA(
          isA<OtpTooSoonException>().having(
            (e) => e.message,
            'message',
            contains('12秒後'),
          ),
        ),
      );

      await repo.setUserIcon('u1', Uint8List.fromList([9, 8, 7]));
      final downloaded = await repo.userIcon('u1');
      expect(downloaded, [9, 8, 7]);
      expect(
        steps,
        contains(
          'PUT bucket.s3.ap-southeast-2.amazonaws.com/icons/users/u1.png',
        ),
      );
    });

    test('sends and parses student courseIds on createUser, updateUser, and profile', () async {
      final capturedBodies = <Map<String, dynamic>>[];
      final mock = MockClient((request) async {
        if (request.method == 'POST' && request.url.path == '/users') {
          capturedBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _jsonResponse({
            'user': {
              'id': 'u-stu',
              'email': 's1@example.com',
              'role': 'student',
              'displayName': '山田 太郎',
              'number': 'S001',
            },
          }, 201);
        }
        if (request.method == 'PUT' && request.url.path == '/users/u-stu') {
          capturedBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _jsonResponse({
            'user': {
              'id': 'u-stu',
              'email': 's1@example.com',
              'role': 'student',
              'displayName': '山田 太郎',
              'number': 'S001',
            },
          });
        }
        if (request.method == 'GET' &&
            request.url.path == '/users/u-stu/profile') {
          return _jsonResponse({
            'profile': {
              'user': {
                'id': 'u-stu',
                'email': 's1@example.com',
                'role': 'student',
                'displayName': '山田 太郎',
                'number': 'S001',
              },
              'lastName': '山田',
              'firstName': '太郎',
              'courseIds': ['AI', 'IS'],
              'emails': [
                {'kind': 'login', 'address': 's1@example.com'},
              ],
            },
          });
        }
        return _jsonResponse({}, 404);
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mock,
      );
      final repo = ApiAuthRepository(client);

      await repo.createUser(
        creatorRole: UserRole.admin,
        user: const NewUser(
          role: UserRole.student,
          email: 's1@example.com',
          lastName: '山田',
          firstName: '太郎',
          number: 'S001',
          courseIds: ['AI', 'IS'],
        ),
      );
      expect(capturedBodies[0]['courseIds'], ['AI', 'IS']);

      // updateUser with courseIds == null must omit key so server keeps existing courses
      await repo.updateUser(
        userId: 'u-stu',
        updaterRole: UserRole.admin,
        data: const UpdateUserData(
          role: UserRole.student,
          email: 's1@example.com',
          lastName: '山田',
          firstName: '太郎',
          number: 'S001',
        ),
      );
      expect(capturedBodies[1].containsKey('courseIds'), isFalse);

      // updateUser with courseIds == [] sends empty list to clear
      await repo.updateUser(
        userId: 'u-stu',
        updaterRole: UserRole.admin,
        data: const UpdateUserData(
          role: UserRole.student,
          email: 's1@example.com',
          lastName: '山田',
          firstName: '太郎',
          number: 'S001',
          courseIds: [],
        ),
      );
      expect(capturedBodies[2]['courseIds'], isEmpty);

      final prof = await repo.profile('u-stu');
      expect(prof.courseIds, ['AI', 'IS']);
    });

    test('fetches institutions, verifies code, and forwards institutionCode on auth APIs', () async {
      final captured = <({String method, String path, Map<String, dynamic>? body})>[];
      final mock = MockClient((request) async {
        final decodedBody = request.body.isEmpty
            ? null
            : jsonDecode(request.body) as Map<String, dynamic>;
        captured.add((
          method: request.method,
          path: request.url.path,
          body: decodedBody,
        ));
        if (request.method == 'GET' && request.url.path == '/institutions') {
          return _jsonResponse({
            'institutions': [
              {'code': 'EDCKCS01', 'name': 'KCS北九州情報専門学校'},
              {'code': 'EDCKCS02', 'name': 'KCS福岡情報専門学校'},
            ],
          });
        }
        if (request.method == 'POST' &&
            request.url.path == '/institutions/verify') {
          final code = decodedBody?['code'];
          if (code == 'EDCKCS01') {
            return _jsonResponse({
              'institution': {'code': 'EDCKCS01', 'name': 'KCS北九州情報専門学校'},
            });
          }
          return _jsonResponse({
            'code': 'INSTITUTION_NOT_FOUND',
            'message': '教育機関コードを確認してください',
          }, 404);
        }
        if (request.method == 'POST' &&
            request.url.path == '/auth/login-destinations') {
          return _jsonResponse({
            'destinations': [
              {
                'kind': 'login',
                'masked': 's1***@example.com',
                'matchesInput': true,
              },
            ],
          });
        }
        if (request.method == 'POST' && request.url.path == '/auth/otp/verify') {
          return _jsonResponse({
            'token': 'jwt-inst-1',
            'user': {
              'id': 'u-stu',
              'email': 's1@example.com',
              'role': 'student',
              'displayName': '山田 太郎',
              'number': 'S001',
              'institutionCode': 'EDCKCS01',
              'institutionName': 'KCS北九州情報専門学校',
            },
          });
        }
        return _jsonResponse({}, 404);
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mock,
      );
      final repo = ApiAuthRepository(client);

      final list = await repo.institutions();
      expect(list.length, 2);
      expect(list[0].code, 'EDCKCS01');
      expect(list[1].name, 'KCS福岡情報専門学校');

      final okInst = await repo.verifyInstitutionCode('edckcs01');
      expect(okInst?.code, 'EDCKCS01');

      final missingInst = await repo.verifyInstitutionCode('UNKNOWN');
      expect(missingInst, isNull);

      await repo.loginDestinations(
        's1@example.com',
        institutionCode: 'EDCKCS01',
      );
      final user = await repo.verifyLoginCode(
        email: 's1@example.com',
        code: '123456',
        institutionCode: 'EDCKCS01',
      );
      expect(user.institutionCode, 'EDCKCS01');
      expect(user.institutionName, 'KCS北九州情報専門学校');

      expect(captured[3].body?['institutionCode'], 'EDCKCS01');
      expect(captured[4].body?['institutionCode'], 'EDCKCS01');
    });
  });

  group('ApiClassRepository', () {
    test(
      'parses courses, extraGrades, and maps duplicate/conflict errors',
      () async {
        final mock = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == '/courses') {
            return _jsonResponse({
              'courses': [
                {'id': 'IS', 'name': '情報システム科', 'years': 3},
              ],
            });
          }
          if (request.method == 'POST' && request.url.path == '/courses') {
            return _jsonResponse({
              'code': 'DUPLICATE_COURSE',
              'message': 'dup',
              'details': {'courseId': 'IS'},
            }, 409);
          }
          if (request.method == 'PUT' && request.url.path == '/classes/C1') {
            return _jsonResponse({
              'code': 'DUPLICATE_CLASS_NAME',
              'message': 'dup name',
              'details': {
                'schoolClass': {
                  'id': 'C1',
                  'year': 2026,
                  'courseId': 'IS',
                  'grade': 1,
                  'name': '1B',
                },
              },
            }, 409);
          }
          if (request.method == 'GET' && request.url.path == '/classes') {
            return _jsonResponse({
              'classes': [
                {
                  'id': 'C1',
                  'year': 2026,
                  'courseId': 'IS',
                  'grade': 1,
                  'name': '1A',
                  'createdBy': 'u-admin',
                  'extraGrades': [2, 3],
                },
              ],
            });
          }
          return _jsonResponse({}, 404);
        });
        final client = ApiClient(
          baseUrl: 'https://api.example.test',
          httpClient: mock,
        );
        final repo = ApiClassRepository(client);

        final courses = await repo.courses();
        expect(courses.single.name, '情報システム科');

        final classes = await repo.search(const ClassQuery(grade: 2));
        expect(classes.single.extraGrades, [2, 3]);

        await expectLater(
          () =>
              repo.addCourse(const Course(id: 'IS', name: '情報システム科', years: 3)),
          throwsA(isA<DuplicateCourseException>()),
        );
        await expectLater(
          () => repo.update(
            const SchoolClass(
              id: 'C1',
              year: 2026,
              courseId: 'IS',
              grade: 1,
              name: '1B',
            ),
          ),
          throwsA(isA<DuplicateClassNameException>()),
        );
      },
    );
  });

  group('ApiSubjectRepository & ApiTimetableRepository', () {
    test(
      'parses subjects, timetable entries, events, and domain exceptions',
      () async {
        final mock = MockClient((request) async {
          if (request.url.path == '/subjects' && request.method == 'GET') {
            return _jsonResponse({
              'subjects': [
                {
                  'id': 'NW',
                  'name': 'ネットワーク',
                  'term': 'firstHalf',
                  'grade': 1,
                  'department': '情報システム科',
                  'absenceLimit': 5,
                  'credits': 2,
                  'teacherNumbers': ['T001'],
                },
              ],
            });
          }
          if (request.url.path == '/timetable/entries' &&
              request.method == 'GET') {
            return _jsonResponse({
              'entries': [
                {
                  'classId': 'C1',
                  'date': '2026-10-05',
                  'period': 1,
                  'subjectId': 'NW',
                  'subjectName': 'ネットワーク',
                  'teacher': '山田太郎',
                  'room': 'A101',
                  'notice': '',
                  'isExam': true,
                },
              ],
            });
          }
          if (request.url.path == '/timetable/events' &&
              request.method == 'PUT') {
            return _jsonResponse({
              'code': 'INVALID_TIMETABLE_EVENT',
              'message': '行事名が不正です',
            }, 400);
          }
          return _jsonResponse({
            'code': 'TIMETABLE_ENTRY_NOT_FOUND',
            'message': 'not found',
            'details': {'date': '2026-10-05', 'period': 1},
          }, 404);
        });

        final client = ApiClient(
          baseUrl: 'https://api.example.test',
          httpClient: mock,
        );
        final subjects = ApiSubjectRepository(client);
        final timetable = ApiTimetableRepository(client);

        final subList = await subjects.search(const SubjectQuery());
        expect(subList.single.teacherNumbers, ['T001']);
        expect(subList.single.absenceLimit, 5);
        expect(subList.single.credits, 2);

        final entry = await timetable.find('C1', DateTime(2026, 10, 5), 1);
        expect(entry?.isExam, isTrue);
        expect(entry?.subjectName, 'ネットワーク');

        await expectLater(
          () => timetable.saveEvent(
            TimetableEvent(
              classId: 'C1',
              date: DateTime(2026, 10, 5),
              title: '遠足',
            ),
          ),
          throwsA(isA<InvalidTimetableEventException>()),
        );
        await expectLater(
          () => timetable.delete('C1', DateTime(2026, 10, 5), 1),
          throwsA(isA<TimetableEntryNotFoundException>()),
        );
      },
    );

    test(
      'parses isPersonal and maps TIMETABLE_CELL_LOCKED exception',
      () async {
        final mock = MockClient((request) async {
          if (request.url.path == '/timetable/entries' &&
              request.method == 'GET') {
            return _jsonResponse({
              'entries': [
                {
                  'classId': 'C1',
                  'date': '2026-12-08',
                  'period': 1,
                  'subjectId': 'NW',
                  'subjectName': 'ネットワーク',
                  'teacher': '',
                  'room': '自分用',
                  'notice': '',
                  'isExam': false,
                  'isPersonal': true,
                },
              ],
            });
          }
          return _jsonResponse({
            'code': 'TIMETABLE_CELL_LOCKED',
            'message': '教員が設定したコマは編集できません',
          }, 409);
        });

        final client = ApiClient(
          baseUrl: 'https://api.example.test',
          httpClient: mock,
        );
        final timetable = ApiTimetableRepository(client);

        final entries = await timetable.findAll(classId: 'C1');
        expect(entries.single.isPersonal, isTrue);
        expect(entries.single.room, '自分用');

        await expectLater(
          () => timetable.save(
            TimetableEntry(
              classId: 'C1',
              date: DateTime(2026, 12, 8),
              period: 1,
              subjectId: 'NW',
              subjectName: 'ネットワーク',
            ),
          ),
          throwsA(isA<TimetableCellLockedException>()),
        );
        await expectLater(
          () => timetable.delete('C1', DateTime(2026, 12, 8), 1),
          throwsA(isA<TimetableCellLockedException>()),
        );
      },
    );

    test(
      'sends credits on create and explicit null on update to clear credits',
      () async {
        final captured = <Map<String, dynamic>>[];
        final mock = MockClient((request) async {
          captured.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _jsonResponse({
            'ok': true,
          }, request.method == 'POST' ? 201 : 200);
        });

        final client = ApiClient(
          baseUrl: 'https://api.example.test',
          httpClient: mock,
        );
        final subjects = ApiSubjectRepository(client);

        await subjects.create(
          const Subject(
            id: 'NW',
            name: 'ネットワーク',
            term: Term.firstHalf,
            grade: 1,
            department: '情報システム科',
            credits: 4,
          ),
        );
        expect(captured[0]['credits'], 4);

        await subjects.update(
          const Subject(
            id: 'NW',
            name: 'ネットワーク',
            term: Term.firstHalf,
            grade: 1,
            department: '情報システム科',
          ),
        );
        expect(captured[1].containsKey('credits'), isTrue);
        expect(captured[1]['credits'], isNull);
      },
    );
  });

  group('ApiClassRoomRepository', () {
    test('uploads file via presigned S3 PUT then commits metadata', () async {
      final steps = <String>[];
      final mock = MockClient((request) async {
        steps.add('${request.method} ${request.url.host}${request.url.path}');
        if (request.url.path.endsWith('/files/presign')) {
          return _jsonResponse({
            'uploadUrl': 'https://s3.ap-southeast-2.amazonaws.com/classroom/C1/files/abc',
            's3Key': 'classroom/C1/files/abc',
          });
        }
        if (request.url.host == 's3.ap-southeast-2.amazonaws.com' &&
            request.method == 'PUT') {
          expect(request.bodyBytes, [1, 2, 3, 4]);
          return http.Response('', 200);
        }
        if (request.url.path.endsWith('/files') && request.method == 'POST') {
          return _jsonResponse({
            'file': {
              'id': 42,
              'classId': 'C1',
              'uploaderId': 'u1',
              'uploaderRole': 'teacher',
              'name': 'syllabus.pdf',
              'size': 4,
              'uploader': '山田 太郎',
              'uploadedAt': '2026-04-01T00:00:00Z',
            },
          }, 201);
        }
        return _jsonResponse({}, 404);
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mock,
      );
      final repo = ApiClassRoomRepository(client);

      final file = await repo.addFile(
        classId: 'C1',
        name: 'syllabus.pdf',
        bytes: Uint8List.fromList([1, 2, 3, 4]),
        uploader: '山田 太郎',
        uploaderId: 'u1',
        uploaderRole: UserRole.teacher,
      );
      expect(file.id, 42);
      expect(file.name, 'syllabus.pdf');
      expect(steps, [
        'POST api.example.test/classroom/classes/C1/files/presign',
        'PUT s3.ap-southeast-2.amazonaws.com/classroom/C1/files/abc',
        'POST api.example.test/classroom/classes/C1/files',
      ]);
    });
  });

  group('ApiChatRepository', () {
    test(
      'withdraws a message through DELETE and parses the tombstone',
      () async {
        String? capturedRequest;
        final mock = MockClient((request) async {
          capturedRequest = '${request.method} ${request.url.path}';
          return _jsonResponse({
            'message': {
              'id': 8,
              'roomId': 'D:u1:u2',
              'senderId': 'u1',
              'body': '',
              'sentAt': '2026-10-05T01:02:03Z',
              'hasImage': false,
              'fileName': null,
              'fileSize': 0,
              'editedAt': null,
              'deletedAt': '2026-10-05T01:03:03Z',
            },
          });
        });
        final repo = ApiChatRepository(
          ApiClient(baseUrl: 'https://api.example.test', httpClient: mock),
        );

        final message = await repo.withdraw(messageId: 8, userId: 'u1');

        expect(capturedRequest, 'DELETE /chat/messages/8');
        expect(message.isDeleted, isTrue);
        expect(message.body, isEmpty);
      },
    );

    test('uploads chat image via regional S3 URL and URL-encodes direct roomId with colons', () async {
      final rawPaths = <String>[];
      final mock = MockClient((request) async {
        rawPaths.add(
          '${request.method} ${request.url.host}${request.url.path}',
        );
        if (request.url.path.endsWith('/attachments/presign')) {
          return _jsonResponse({
            'uploadUrl': 'https://bucket.s3.ap-southeast-2.amazonaws.com/chat/D%3Au1%3Au2/img-1.png',
            's3Key': 'chat/D:u1:u2/img-1.png',
          });
        }
        if (request.url.host == 'bucket.s3.ap-southeast-2.amazonaws.com' &&
            request.method == 'PUT') {
          expect(request.headers['content-type'], 'image/png');
          expect(request.bodyBytes, [137, 80, 78, 71]);
          return http.Response('', 200);
        }
        if (request.url.path.endsWith('/messages') &&
            request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect((body['image'] as Map)['s3Key'], 'chat/D:u1:u2/img-1.png');
          return _jsonResponse({
            'message': {
              'id': 7,
              'roomId': 'D:u1:u2',
              'senderId': 'u1',
              'body': '画像です',
              'sentAt': '2026-10-05T01:02:03Z',
              'hasImage': true,
              'fileName': null,
              'fileSize': 0,
              'editedAt': null,
            },
          }, 201);
        }
        if (request.url.path == '/chat/messages/7/image' &&
            request.method == 'GET') {
          return _jsonResponse({
            'image': {
              'mime': 'image/png',
              'downloadUrl': 'https://bucket.s3.ap-southeast-2.amazonaws.com/chat/D%3Au1%3Au2/img-1.png',
            },
          });
        }
        if (request.url.host == 'bucket.s3.ap-southeast-2.amazonaws.com' &&
            request.method == 'GET') {
          return http.Response.bytes([137, 80, 78, 71], 200);
        }
        return _jsonResponse({}, 404);
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mock,
      );
      final repo = ApiChatRepository(client);

      final msg = await repo.send(
        roomId: 'D:u1:u2',
        senderId: 'u1',
        body: '画像です',
        image: ChatImage(
          bytes: Uint8List.fromList([137, 80, 78, 71]),
          mime: 'image/png',
        ),
      );
      expect(msg.id, 7);
      expect(msg.hasImage, isTrue);

      final img = await repo.image(7, userId: 'u1');
      expect(img?.mime, 'image/png');
      expect(img?.bytes, [137, 80, 78, 71]);
      expect(
        rawPaths.first,
        'POST api.example.test/chat/rooms/D%3Au1%3Au2/attachments/presign',
      );
    });

    test(
      'leaveGroup calls POST /chat/rooms/{roomId}/leave and maps access errors',
      () async {
        var notified = 0;
        String? capturedPath;
        final mock = MockClient((request) async {
          capturedPath = '${request.method} ${request.url.path}';
          if (request.url.path == '/chat/rooms/grp%3A1/leave') {
            return _jsonResponse({'ok': true});
          }
          return _jsonResponse({
            'code': 'CHAT_ROOM_ACCESS',
            'message': 'アクセス不可',
          }, 403);
        });

        final client = ApiClient(
          baseUrl: 'https://api.example.test',
          httpClient: mock,
        );
        final repo = ApiChatRepository(client);
        repo.changes.addListener(() => notified++);

        await repo.leaveGroup(roomId: 'grp:1', userId: 'u2');
        expect(capturedPath, 'POST /chat/rooms/grp%3A1/leave');
        expect(notified, 1);

        await expectLater(
          () => repo.leaveGroup(roomId: 'D:u1:u2', userId: 'u1'),
          throwsA(isA<ChatRoomAccessException>()),
        );
      },
    );
  });

  group('ApiNotificationRepository, ApiApplicationRepository & ApiAcademicRecordsRepository', () {
    test('loads anonymized classroom slots and saves admin block settings', () async {
      Map<String, dynamic>? savedBody;
      final mock = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path == '/applications/classroom-slots') {
          return _jsonResponse({
            'approvedSlots': [
              {
                'classroomId': 'room-1',
                'usageDate': '2026-10-10',
                'startMinute': 600,
                'endMinute': 660,
              },
            ],
            'blockedSlots': [],
          });
        }
        if (request.method == 'PUT' &&
            request.url.path == '/applications/classroom-slots') {
          savedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return _jsonResponse({'ok': true});
        }
        return _jsonResponse({}, 404);
      });
      final repository = ApiApplicationRepository(
        ApiClient(baseUrl: 'https://api.example.test', httpClient: mock),
      );

      final usage = await repository.classroomUsage();
      expect(usage.approvedSlots.single.classroomId, 'room-1');
      expect(usage.approvedSlots.single.startMinute, 600);
      expect(usage.blockedSlots, isEmpty);

      await repository.saveClassroomBlockedSlots(
        slots: const [
          ClassroomTimeSlot(
            classroomId: 'room-1',
            usageDate: '2026-10-10',
            startMinute: 720,
            endMinute: 780,
          ),
        ],
        actorUserId: 'admin',
      );
      expect(savedBody?['blockedSlots'], [
        {
          'classroomId': 'room-1',
          'usageDate': '2026-10-10',
          'startMinute': 720,
          'endMinute': 780,
        },
      ]);
    });

    test(
      'deletes read notifications through the authenticated endpoint',
      () async {
        String? capturedRequest;
        final mock = MockClient((request) async {
          if (request.method == 'DELETE' &&
              request.url.path == '/notifications/read') {
            capturedRequest = '${request.method} ${request.url.path}';
            return _jsonResponse({'ok': true});
          }
          return _jsonResponse({}, 404);
        });

        final notifications = ApiNotificationRepository(
          ApiClient(baseUrl: 'https://api.example.test', httpClient: mock),
        );
        await notifications.deleteRead('u1');

        expect(capturedRequest, 'DELETE /notifications/read');
      },
    );

    test('handles notifications, multi-step applications, and records error mapping', () async {
      final mock = MockClient((request) async {
        if (request.url.path == '/notifications' && request.method == 'GET') {
          return _jsonResponse({
            'notifications': [
              {
                'id': 1,
                'userId': 'u1',
                'classId': 'C1',
                'refId': 'D:u1:u2',
                'kind': 'chat_message',
                'title': '新着メッセージ',
                'body': 'こんにちは',
                'createdAt': '2026-10-05T00:00:00Z',
                'readAt': null,
                'deliveredAt': null,
              },
            ],
          });
        }
        if (request.url.path == '/applications' && request.method == 'POST') {
          return _jsonResponse({
            'application': {
              'id': 'app-1',
              'applicantUserId': 'u-stu',
              'type': 'absence',
              'payload': {'absenceDate': '2026-10-06', 'reason': '体調不良'},
              'status': 'pending',
              'submittedAt': '2026-10-05T00:00:00Z',
              'updatedAt': '2026-10-05T00:00:00Z',
              'reviewerUserId': null,
              'reviewedAt': null,
              'rejectionReason': '',
              'approvedSteps': 0,
              'requiredSteps': 2,
              'revision': 1,
              'nextStepRoleIds': ['teacher', 'admin'],
              'approverUserIds': [],
            },
          });
        }
        if (request.url.path == '/records/grades' && request.method == 'PUT') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if ((body['score'] as num) > 100) {
            return _jsonResponse({
              'code': 'INVALID_INPUT',
              'message': '点数範囲外',
            }, 400);
          }
          return _jsonResponse({
            'code': 'RECORDS_PERMISSION_DENIED',
            'message': '権限なし',
          }, 403);
        }
        if (request.url.path == '/records/attendance' &&
            request.method == 'GET') {
          return _jsonResponse({
            'records': [
              {
                'id': 3,
                'classId': 'C1',
                'studentId': 'u-stu',
                'date': '2026-10-05',
                'subjectId': 'NW',
                'period': 1,
                'status': 'present',
                'note': '',
                'recordedBy': 'u-teacher',
              },
            ],
          });
        }
        return _jsonResponse({}, 404);
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mock,
      );
      final notifications = ApiNotificationRepository(client);
      final applications = ApiApplicationRepository(client);
      final records = ApiAcademicRecordsRepository(client);

      final notifList = await notifications.forUser('u1');
      expect(notifList.single.kind, NotificationKind.chatMessage);
      expect(notifList.single.isRead, isFalse);

      final app = await applications.submit(
        applicantUserId: 'u-stu',
        type: 'absence',
        payload: {'absenceDate': '2026-10-06', 'reason': '体調不良'},
      );
      expect(app.isMultiStep, isTrue);
      expect(app.nextStepRoleIds, {'teacher', 'admin'});

      final att = await records.attendance(
        userId: 'u-stu',
        role: UserRole.student,
      );
      expect(att.single.status, AttendanceStatus.present);

      // 400 INVALID_INPUT must surface as ApiException (not RecordsPermissionException)
      await expectLater(
        () => records.saveGrade(
          record: const GradeRecord(
            id: 0,
            classId: 'C1',
            studentId: 'u-stu',
            subjectId: 'NW',
            term: '前期',
            score: 120,
            recordedBy: 'u-teacher',
          ),
          actorId: 'u-teacher',
          actorRole: UserRole.teacher,
        ),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'INVALID_INPUT'),
        ),
      );

      // 403 must surface as RecordsPermissionException
      await expectLater(
        () => records.saveGrade(
          record: const GradeRecord(
            id: 0,
            classId: 'C1',
            studentId: 'u-stu',
            subjectId: 'NW',
            term: '前期',
            score: 80,
            recordedBy: 'u-stu',
          ),
          actorId: 'u-stu',
          actorRole: UserRole.student,
        ),
        throwsA(isA<RecordsPermissionException>()),
      );
    });
  });

  group('ApiAcademicConfigStore', () {
    test(
      'returns null on 404, parses GET response, and sends PUT payload',
      () async {
        Map<String, dynamic>? savedBody;
        var saved = false;
        final mock = MockClient((request) async {
          if (request.url.path == '/settings/academic' &&
              request.method == 'GET') {
            if (!saved) {
              return _jsonResponse({
                'code': 'ACADEMIC_CONFIG_NOT_FOUND',
                'message': 'not found',
              }, 404);
            }
            return _jsonResponse(savedBody!);
          }
          if (request.url.path == '/settings/academic' &&
              request.method == 'PUT') {
            savedBody = jsonDecode(request.body) as Map<String, dynamic>;
            saved = true;
            return _jsonResponse({'ok': true, ...savedBody!});
          }
          return _jsonResponse({}, 404);
        });

        final client = ApiClient(
          baseUrl: 'https://api.example.test',
          httpClient: mock,
        );
        final store = ApiAcademicConfigStore(client);

        expect(await store.load(), isNull);

        const config = AcademicConfig(
          terms: [
            AcademicTerm(id: 'term1', label: '夏期'),
            AcademicTerm(id: 'term2', label: '冬期'),
            AcademicTerm(id: 'term3', label: '春期'),
          ],
          gradeLabels: ['初級', '中級', '上級'],
        );
        await store.save(config);
        expect(savedBody, {
          'terms': [
            {'id': 'term1', 'label': '夏期'},
            {'id': 'term2', 'label': '冬期'},
            {'id': 'term3', 'label': '春期'},
          ],
          'grades': {
            'count': 3,
            'labels': ['初級', '中級', '上級'],
          },
        });

        final loaded = await store.load();
        expect(loaded, config);
      },
    );
  });

  group('ApiTimetablePeriodConfigStore', () {
    test('loads and saves the shared timetable period config', () async {
      Map<String, dynamic>? savedBody;
      final mock = MockClient((request) async {
        if (request.url.path != '/settings/timetable') {
          return _jsonResponse({}, 404);
        }
        if (request.method == 'GET') {
          return _jsonResponse(TimetablePeriodConfig.defaults.toJson());
        }
        savedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return _jsonResponse({'ok': true, ...savedBody!});
      });
      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mock,
      );
      final store = ApiTimetablePeriodConfigStore(client);
      final config = await store.load();
      expect(config.periodCount, 5);

      final updated = config.withPeriodCount(6);
      await store.save(updated);
      expect(savedBody, updated.toJson());
    });
  });

  group('ApiAttendanceConfigStore & ApiApplicationRepository.approve', () {
    test('loads and saves shared attendance rules including notice limits', () async {
      Map<String, dynamic>? savedBody;
      final mock = MockClient((request) async {
        if (request.url.path != '/settings/attendance') {
          return _jsonResponse({}, 404);
        }
        if (request.method == 'GET') {
          return _jsonResponse(const AttendanceRules().toJson());
        }
        savedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return _jsonResponse({'ok': true, ...savedBody!});
      });
      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mock,
      );
      final store = ApiAttendanceConfigStore(client);
      final loaded = await store.load();
      expect(loaded.lateLimitMinutes, 30);
      expect(loaded.earlyLeaveLimitMinutes, 30);

      const next = AttendanceRules(
        lateEarlyPerShortage: 2,
        shortagePerAbsence: 4,
        lateLimitMinutes: 15,
        earlyLeaveLimitMinutes: 20,
      );
      await store.save(next);
      expect(savedBody, next.toJson());
    });

    test('parses attendanceSync.updatedCount from approve response', () async {
      final mock = MockClient((request) async {
        if (request.url.path == '/applications/app-1/approve') {
          return _jsonResponse({
            'ok': true,
            'attendanceSync': {'updatedCount': 3},
          });
        }
        return _jsonResponse({'ok': true});
      });
      final repo = ApiApplicationRepository(
        ApiClient(baseUrl: 'https://api.example.test', httpClient: mock),
      );
      final count = await repo.approve(
        applicationId: 'app-1',
        reviewerUserId: 'u-admin',
      );
      expect(count, 3);

      final nonNotice = await repo.approve(
        applicationId: 'app-2',
        reviewerUserId: 'u-admin',
      );
      expect(nonNotice, isNull);
    });
  });
}
