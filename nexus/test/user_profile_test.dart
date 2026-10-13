import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/database/app_database.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/icon_image.dart';
import 'package:nexus/features/auth/image_picker_service.dart';
import 'package:nexus/features/auth/sqflite_auth_repository.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/auth/user_avatar.dart';
import 'package:nexus/features/auth/user_profile_screen.dart';
import 'package:nexus/features/class_room/class_room_repository.dart';
import 'package:nexus/features/class_room/class_room_screen.dart';
import 'package:nexus/features/class_room/local_file_service.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

NewUser _student({
  String email = 'taro@example.com',
  String number = 'S001',
}) =>
    NewUser(
      role: UserRole.student,
      email: email,
      lastName: '山田',
      firstName: '太郎',
      lastNameKana: 'やまだ',
      firstNameKana: 'たろう',
      number: number,
      gender: '男性',
      address: '群馬県太田市あいう町1-2-3',
      birthDate: '20050401',
      phone2: '090-1234-5678',
    );

NewUser _teacher({
  UserRole role = UserRole.teacher,
  String email = 't@example.com',
  String number = 'T001',
}) =>
    NewUser(
      role: role,
      email: email,
      password: 'password1',
      lastName: '佐藤',
      firstName: '先生',
      lastNameKana: 'さとう',
      firstNameKana: 'せんせい',
      number: number,
      address: '群馬県太田市あいう町4-5-6',
      birthDate: '19800315',
      phone2: '08011112222',
    );

/// 指定の大きさの単色のPNG（画像の縮小・表示のテスト用）
Future<Uint8List> _makePng(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const Color(0xFF3366CC),
  );
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

class _FakePicker implements ImagePickerService {
  _FakePicker(this.result);

  final PickedLocalFile? result;
  int calls = 0;

  @override
  Future<PickedLocalFile?> pickImage() async {
    calls++;
    return result;
  }
}

class _NoFileService implements LocalFileService {
  @override
  Future<List<PickedLocalFile>> pickFiles() async => const [];

  @override
  Future<bool> saveFile(String name, Uint8List bytes) async => false;
}

/// メモリ版とSQLite版が、プロフィールとアイコンについて同じ規則で動くことを確かめる
void _contract(String label, Future<AuthRepository> Function() open) {
  group(label, () {
    late AuthRepository repo;
    late AppUser admin;
    late AppUser student;

    setUp(() async {
      repo = await open();
      admin = await repo.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password1',
      );
      student = await repo.createUser(
        creatorRole: UserRole.teacher,
        user: _student(),
      );
    });

    test('学生のプロフィールに、個人情報とメールアドレスが入る', () async {
      final profile = await repo.profile(student.id);

      expect(profile.user.role, UserRole.student);
      expect(profile.fullName, '山田 太郎');
      expect(profile.fullNameKana, 'やまだ たろう');
      expect(profile.gender, '男性');
      expect(profile.birthDate, '20050401');
      expect(profile.birthDateLabel, '2005年4月1日');
      expect(profile.address, '群馬県太田市あいう町1-2-3');
      expect(profile.phone2, '09012345678');
      expect(profile.user.number, 'S001');
      expect(
        [for (final e in profile.emails) e.address],
        contains('taro@example.com'),
      );
    });

    test('教員のプロフィールに、職種のロールと教員番号が入る', () async {
      final career = await repo.createUser(
        creatorRole: UserRole.admin,
        user: _teacher(role: UserRole.careerTeacher),
      );
      final profile = await repo.profile(career.id);

      expect(profile.user.role, UserRole.careerTeacher);
      expect(profile.user.number, 'T001');
      expect(profile.fullName, '佐藤 先生');
    });

    test('管理者は個人情報を持たず、メールアドレスだけ', () async {
      final profile = await repo.profile(admin.id);

      expect(profile.user.role, UserRole.admin);
      expect(profile.fullName, 'admin@example.com');
      expect(profile.birthDateLabel, '');
      expect(profile.address, '');
      expect(profile.emails.single.address, 'admin@example.com');
    });

    test('いないユーザーのプロフィールは InvalidCredentialsException', () async {
      await expectLater(
        repo.profile('nobody'),
        throwsA(isA<InvalidCredentialsException>()),
      );
    });

    test('アイコンは最初は未設定で、設定すると取り出せ、上書き・削除もできる', () async {
      expect(await repo.userIcon(student.id), isNull);

      await repo.setUserIcon(student.id, Uint8List.fromList([1, 2, 3]));
      expect(await repo.userIcon(student.id), [1, 2, 3]);

      await repo.setUserIcon(student.id, Uint8List.fromList([9, 8]));
      expect(await repo.userIcon(student.id), [9, 8]);

      await repo.removeUserIcon(student.id);
      expect(await repo.userIcon(student.id), isNull);
      // 設定していなくても削除は失敗しない
      await repo.removeUserIcon(student.id);
    });

    test('アイコンは人ごとに別で、他の人のアイコンは変わらない', () async {
      await repo.setUserIcon(student.id, Uint8List.fromList([1]));
      expect(await repo.userIcon(admin.id), isNull);
    });

    test('空の画像・いないユーザーへのアイコンは設定できない', () async {
      await expectLater(
        repo.setUserIcon(student.id, Uint8List(0)),
        throwsA(isA<InvalidUserInputException>()),
      );
      await expectLater(
        repo.setUserIcon('nobody', Uint8List.fromList([1])),
        throwsA(isA<InvalidCredentialsException>()),
      );
    });
  });
}

void main() {
  setUpAll(sqfliteFfiInit);

  _contract('InMemoryAuthRepository', () async => InMemoryAuthRepository());

  group('SqfliteAuthRepository', () {
    final opened = <Database>[];

    tearDown(() async {
      for (final db in opened) {
        if (db.isOpen) await db.close();
      }
      opened.clear();
    });

    _contract('プロフィールとアイコンの規則', () async {
      final db = await AppDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      opened.add(db);
      return SqfliteAuthRepository(db);
    });

    test('アイコンはアプリを閉じて開き直しても残る', () async {
      final dir = Directory.systemTemp.createTempSync('nexus_icon_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/nexus.db';

      var db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      var repo = SqfliteAuthRepository(db);
      final student = await repo.createUser(
        creatorRole: UserRole.teacher,
        user: _student(),
      );
      await repo.setUserIcon(student.id, Uint8List.fromList([1, 2, 3, 4]));
      await db.close();

      db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      opened.add(db);
      repo = SqfliteAuthRepository(db);
      expect(await repo.userIcon(student.id), [1, 2, 3, 4]);
    });

    test('version 15 のDBを開くと、データを残して user_icons が足される', () async {
      final dir = Directory.systemTemp.createTempSync('nexus_icon_migrate');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/nexus.db';

      var db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      final student = await SqfliteAuthRepository(db).createUser(
        creatorRole: UserRole.teacher,
        user: _student(),
      );
      // version 15（アイコンのテーブルが無い状態）に戻す
      await db.execute('DROP TABLE user_icons');
      await db.execute('PRAGMA user_version = 15');
      await db.close();

      db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      opened.add(db);
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'user_icons'",
      );
      expect(tables, hasLength(1));

      final repo = SqfliteAuthRepository(db);
      expect((await repo.profile(student.id)).fullName, '山田 太郎');
      expect(await repo.userIcon(student.id), isNull);
      await repo.setUserIcon(student.id, Uint8List.fromList([5]));
      expect(await repo.userIcon(student.id), [5]);
    });
  });

  group('prepareIconImage', () {
    testWidgets('大きな画像も、中央を正方形に切り取った 256×256 の PNG になる', (tester) async {
      await tester.runAsync(() async {
        final source = await _makePng(800, 400);
        final result = await prepareIconImage(source);

        final codec = await ui.instantiateImageCodec(result);
        final image = (await codec.getNextFrame()).image;
        expect(image.width, kIconSize);
        expect(image.height, kIconSize);
        expect(result.length, lessThan(source.length * 2));
      });
    });

    testWidgets('画像でないものは IconImageException', (tester) async {
      await tester.runAsync(() async {
        await expectLater(
          prepareIconImage(Uint8List.fromList(List.filled(64, 7))),
          throwsA(isA<IconImageException>()),
        );
      });
    });

    test('空・大きすぎる画像は読み込まずに断る', () async {
      await expectLater(
        prepareIconImage(Uint8List(0)),
        throwsA(isA<IconImageException>()),
      );
      await expectLater(
        prepareIconImage(Uint8List(kMaxIconSourceBytes + 1)),
        throwsA(
          isA<IconImageException>().having(
            (e) => e.message,
            'message',
            contains('大きすぎます'),
          ),
        ),
      );
    });
  });

  group('UserAvatar', () {
    testWidgets('アイコンがあれば画像、無ければ人型のマーク', (tester) async {
      final repo = InMemoryAuthRepository();
      final png = (await tester.runAsync(() => _makePng(4, 4)))!;
      final withIcon = (await tester.runAsync(
        () => repo.createUser(creatorRole: UserRole.teacher, user: _student()),
      ))!;
      final withoutIcon = (await tester.runAsync(
        () => repo.createUser(
          creatorRole: UserRole.teacher,
          user: _student(email: 'b@example.com', number: 'S002'),
        ),
      ))!;
      await tester.runAsync(() => repo.setUserIcon(withIcon.id, png));
      final icons = UserIconCache(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                UserAvatar(
                  key: const ValueKey('with'),
                  userId: withIcon.id,
                  name: '山田 太郎',
                  cache: icons,
                ),
                UserAvatar(
                  key: const ValueKey('without'),
                  userId: withoutIcon.id,
                  name: '山田 次郎',
                  cache: icons,
                ),
              ],
            ),
          ),
        ),
      );
      // 読み込みが終わって、通知で作り直される
      await tester.pump();
      await tester.pump();

      CircleAvatar avatarOf(String key) => tester.widget<CircleAvatar>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(CircleAvatar),
            ),
          );
      expect(avatarOf('with').backgroundImage, isA<MemoryImage>());
      expect(avatarOf('without').backgroundImage, isNull);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('without')),
          matching: find.byIcon(Icons.person_outline),
        ),
        findsOneWidget,
      );
    });

    testWidgets('キャッシュが無い（ログインしていない）ときは、いつも人型のマーク', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: UserAvatar(userId: 'x', name: 'だれか')),
        ),
      );
      expect(find.byIcon(Icons.person_outline), findsOneWidget);
    });

    testWidgets('アイコンを変えると、置いてある場所の表示も変わる', (tester) async {
      final repo = InMemoryAuthRepository();
      final png = (await tester.runAsync(() => _makePng(4, 4)))!;
      final user = (await tester.runAsync(
        () => repo.createUser(creatorRole: UserRole.teacher, user: _student()),
      ))!;
      final icons = UserIconCache(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UserAvatar(userId: user.id, name: '山田 太郎', cache: icons),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byIcon(Icons.person_outline), findsOneWidget);

      await tester.runAsync(() => icons.set(user.id, png));
      await tester.pump();
      expect(find.byIcon(Icons.person_outline), findsNothing);

      await tester.runAsync(() => icons.remove(user.id));
      await tester.pump();
      expect(find.byIcon(Icons.person_outline), findsOneWidget);
    });
  });

  group('ユーザー画面', () {
    Future<AppUser> createUser(
      WidgetTester tester,
      AuthRepository repo,
      NewUser user, {
      UserRole creator = UserRole.admin,
    }) async =>
        (await tester.runAsync(
          () => repo.createUser(creatorRole: creator, user: user),
        ))!;

    Future<void> pumpProfile(
      WidgetTester tester, {
      required AuthRepository repo,
      required AppUser user,
      ImagePickerService? picker,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: UserProfileScreen(
            user: user,
            repository: repo,
            icons: UserIconCache(repo),
            imagePicker: picker ?? _FakePicker(null),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('学生は氏名・個人情報・ロール・学籍番号を確認できる', (tester) async {
      final repo = InMemoryAuthRepository();
      final user = await createUser(tester, repo, _student());
      await pumpProfile(tester, repo: repo, user: user);

      expect(
        tester.widget<Text>(find.byKey(kProfileRoleKey)).data,
        '学生',
      );
      expect(find.text('山田 太郎'), findsWidgets);
      expect(find.text('やまだ たろう'), findsOneWidget);
      expect(find.text('学籍番号'), findsOneWidget);
      expect(find.text('S001'), findsOneWidget);
      expect(find.text('男性'), findsOneWidget);
      expect(find.text('2005年4月1日'), findsOneWidget);
      expect(find.text('群馬県太田市あいう町1-2-3'), findsOneWidget);
      expect(find.text('09012345678'), findsOneWidget);
      expect(find.text('taro@example.com'), findsOneWidget);
      expect(find.text('作成できるユーザー'), findsOneWidget);
      expect(find.text('なし'), findsOneWidget);
    });

    testWidgets('教員は職種のロールと教員番号、作れるユーザーが出る', (tester) async {
      final repo = InMemoryAuthRepository();
      final user = await createUser(
        tester,
        repo,
        _teacher(role: UserRole.seniorTeacher),
      );
      await pumpProfile(tester, repo: repo, user: user);

      expect(
        tester.widget<Text>(find.byKey(kProfileRoleKey)).data,
        '教員（上位）',
      );
      expect(find.text('教員番号'), findsOneWidget);
      expect(find.text('T001'), findsOneWidget);
      expect(
        find.text('教員（通常）、教員（就職）、教員（事務）、教員（広報）、学生'),
        findsOneWidget,
      );
    });

    testWidgets('就職の教員は、作れるユーザーが「なし」と出る', (tester) async {
      final repo = InMemoryAuthRepository();
      final user = await createUser(
        tester,
        repo,
        _teacher(role: UserRole.careerTeacher),
      );
      await pumpProfile(tester, repo: repo, user: user);

      expect(
        tester.widget<Text>(find.byKey(kProfileRoleKey)).data,
        '教員（就職）',
      );
      expect(find.text('なし'), findsOneWidget);
    });

    testWidgets('管理者は個人情報の欄が出ず、ロールとメールアドレスだけ', (tester) async {
      final repo = InMemoryAuthRepository();
      final admin = (await tester.runAsync(
        () => repo.createInitialAdmin(
          email: 'admin@example.com',
          password: 'password1',
        ),
      ))!;
      await pumpProfile(tester, repo: repo, user: admin);

      expect(tester.widget<Text>(find.byKey(kProfileRoleKey)).data, '管理者');
      expect(find.text('基本情報'), findsNothing);
      expect(find.text('admin@example.com'), findsWidgets);
    });

    testWidgets('画像を選ぶとアイコンが保存され、削除ボタンが出る。削除すると戻る', (tester) async {
      final repo = InMemoryAuthRepository();
      final user = await createUser(tester, repo, _student());
      final png = (await tester.runAsync(() => _makePng(400, 200)))!;
      final picker = _FakePicker(
        PickedLocalFile(
          name: 'me.png',
          size: png.length,
          readBytes: () async => png,
        ),
      );
      await pumpProfile(tester, repo: repo, user: user, picker: picker);
      expect(find.byKey(kProfileIconRemoveKey), findsNothing);

      await tester.tap(find.byKey(kProfileIconChangeKey));
      // 画像の縮小は本物の非同期処理なので、少し待つ
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
      await tester.pumpAndSettle();

      expect(picker.calls, 1);
      expect(find.text('アイコンを変更しました'), findsOneWidget);
      final saved = await tester.runAsync(() => repo.userIcon(user.id));
      expect(saved, isNotNull);
      expect(find.byKey(kProfileIconRemoveKey), findsOneWidget);

      await tester.tap(find.byKey(kProfileIconRemoveKey));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(() => repo.userIcon(user.id)), isNull);
      expect(find.byKey(kProfileIconRemoveKey), findsNothing);
    });

    testWidgets('選ばずに閉じたら何も変わらない', (tester) async {
      final repo = InMemoryAuthRepository();
      final user = await createUser(tester, repo, _student());
      await pumpProfile(tester, repo: repo, user: user);

      await tester.tap(find.byKey(kProfileIconChangeKey));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
      expect(await tester.runAsync(() => repo.userIcon(user.id)), isNull);
    });

    testWidgets('大きすぎる画像は、読み込まずに断る', (tester) async {
      final repo = InMemoryAuthRepository();
      final user = await createUser(tester, repo, _student());
      final picker = _FakePicker(
        PickedLocalFile(
          name: 'huge.png',
          size: kMaxIconSourceBytes + 1,
          readBytes: () async => throw StateError('読み込んではいけない'),
        ),
      );
      await pumpProfile(tester, repo: repo, user: user, picker: picker);

      await tester.tap(find.byKey(kProfileIconChangeKey));
      await tester.pumpAndSettle();

      expect(find.textContaining('画像が大きすぎます'), findsOneWidget);
      expect(await tester.runAsync(() => repo.userIcon(user.id)), isNull);
    });

    testWidgets('画像でないファイルは、メッセージを出して保存しない', (tester) async {
      final repo = InMemoryAuthRepository();
      final user = await createUser(tester, repo, _student());
      final picker = _FakePicker(
        PickedLocalFile(
          name: 'note.txt',
          size: 64,
          readBytes: () async => Uint8List.fromList(List.filled(64, 7)),
        ),
      );
      await pumpProfile(tester, repo: repo, user: user, picker: picker);

      await tester.tap(find.byKey(kProfileIconChangeKey));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('画像として読み込めませんでした'), findsOneWidget);
      expect(await tester.runAsync(() => repo.userIcon(user.id)), isNull);
    });
  });

  group('クラスルームの投稿者のアイコン', () {
    testWidgets('投稿者名の横に、その人のアイコンが出る', (tester) async {
      final auth = InMemoryAuthRepository();
      final png = (await tester.runAsync(() => _makePng(4, 4)))!;
      final author = (await tester.runAsync(
        () => auth.createUser(creatorRole: UserRole.teacher, user: _student()),
      ))!;
      await tester.runAsync(() => auth.setUserIcon(author.id, png));

      final rooms = InMemoryClassRoomRepository();
      await tester.runAsync(
        () => rooms.addPost(
          classId: 'C1',
          author: author.displayName,
          title: 'お知らせ',
          body: '明日は持ち物があります',
          authorId: author.id,
          authorRole: UserRole.student,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ClassRoomScreen(
            schoolClass: SchoolClass(
              id: 'C1',
              year: 2026,
              courseId: 'IS',
              grade: 1,
              name: '1年A組',
            ),
            repository: rooms,
            fileService: _NoFileService(),
            onOpenTimetable: () {},
            iconCache: UserIconCache(auth),
            actorId: author.id,
            actorRole: UserRole.student,
            authorName: author.displayName,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('お知らせ'), findsOneWidget);
      final avatar = find.descendant(
        of: find.byType(Card),
        matching: find.byType(UserAvatar),
      );
      expect(avatar, findsOneWidget);
      expect(tester.widget<UserAvatar>(avatar).userId, author.id);
      expect(
        tester
            .widget<CircleAvatar>(
              find.descendant(of: avatar, matching: find.byType(CircleAvatar)),
            )
            .backgroundImage,
        isA<MemoryImage>(),
      );
    });
  });
}
