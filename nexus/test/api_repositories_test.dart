import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus/api/api_auth_repository.dart';
import 'package:nexus/api/api_class_repository.dart';
import 'package:nexus/api/api_class_room_repository.dart';
import 'package:nexus/api/api_client.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';

void main() {
  group('ApiClient', () {
    test('attaches Bearer token and retries once on 503', () async {
      var attempts = 0;
      String? capturedAuth;
      final mock = MockClient((request) async {
        attempts++;
        capturedAuth = request.headers['authorization'];
        if (attempts == 1) {
          return http.Response('{"code":"RESUMING","message":"booting"}', 503);
        }
        return http.Response(
          jsonEncode({'ok': true}),
          200,
          headers: {'content-type': 'application/json'},
        );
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

    test('maps structured API errors to ApiException', () async {
      final mock = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'code': 'DUPLICATE_EMAIL',
            'message': 'dup',
            'details': {'email': 'a@example.com'},
          }),
          409,
          headers: {'content-type': 'application/json'},
        ),
      );
      final client = ApiClient(baseUrl: 'https://example.test', httpClient: mock);
      final auth = ApiAuthRepository(client);

      await expectLater(
        () => auth.createInitialAdmin(
          email: 'a@example.com',
          password: 'password123',
        ),
        throwsA(isA<DuplicateEmailException>()),
      );
    });
  });

  group('ApiAuthRepository', () {
    test('stores issued JWT token on initial admin creation', () async {
      String? persistedToken;
      final mock = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/auth/initial-admin');
        return http.Response(
          jsonEncode({
            'token': 'issued-jwt-abc',
            'user': {
              'id': 'user-1',
              'email': 'admin@example.com',
              'role': 'admin',
              'displayName': 'admin@example.com',
              'number': null,
            },
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      final client = ApiClient(baseUrl: 'https://example.test', httpClient: mock);
      final repo = ApiAuthRepository(
        client,
        onTokenIssued: (t) async => persistedToken = t,
      );

      final user = await repo.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password123',
      );
      expect(user.id, 'user-1');
      expect(user.role, UserRole.admin);
      expect(client.token, 'issued-jwt-abc');
      expect(persistedToken, 'issued-jwt-abc');
    });
  });

  group('ApiClassRepository & ApiClassRoomRepository', () {
    test('parses courses and throws DuplicateCourseException on 409', () async {
      final mock = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/courses') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'courses': [
                  {'id': 'IS', 'name': '情報システム科', 'years': 2},
                ],
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'code': 'DUPLICATE_COURSE',
              'message': 'dup',
              'details': {'courseId': 'IS'},
            }),
          ),
          409,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final client = ApiClient(baseUrl: 'https://example.test', httpClient: mock);
      final repo = ApiClassRepository(client);

      final courses = await repo.courses();
      expect(courses.length, 1);
      expect(courses.first.name, '情報システム科');

      await expectLater(
        () => repo.addCourse(const Course(id: 'IS', name: '情報システム科', years: 2)),
        throwsA(isA<DuplicateCourseException>()),
      );
    });

    test('uploads file via presigned S3 PUT then commits metadata', () async {
      final steps = <String>[];
      final mock = MockClient((request) async {
        steps.add('${request.method} ${request.url.host}${request.url.path}');
        if (request.url.path.endsWith('/files/presign')) {
          return http.Response(
            jsonEncode({
              'uploadUrl': 'https://s3.example.test/classroom/C1/files/abc',
              's3Key': 'classroom/C1/files/abc',
            }),
            200,
          );
        }
        if (request.url.host == 's3.example.test' && request.method == 'PUT') {
          expect(request.bodyBytes, [1, 2, 3, 4]);
          return http.Response('', 200);
        }
        if (request.url.path.endsWith('/files') && request.method == 'POST') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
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
              }),
            ),
            201,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 404);
      });

      final client = ApiClient(baseUrl: 'https://api.example.test', httpClient: mock);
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
        'PUT s3.example.test/classroom/C1/files/abc',
        'POST api.example.test/classroom/classes/C1/files',
      ]);
    });
  });
}
