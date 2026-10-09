import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/class_room/class_room.dart';
import 'package:nexus/features/class_room/class_room_files_screen.dart';
import 'package:nexus/features/class_room/class_room_repository.dart';
import 'package:nexus/features/class_room/class_room_screen.dart';
import 'package:nexus/features/class_room/local_file_service.dart';
import 'package:nexus/features/school_class/class_repository.dart';
import 'package:nexus/features/school_class/course.dart';
import 'package:nexus/features/school_class/school_class.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/main.dart';

const _course = Course(id: 'IS', name: '情報システム科', years: 3);
const _class1 = SchoolClass(
  id: 'IS1A',
  year: 2026,
  courseId: 'IS',
  grade: 1,
  name: '1年A組',
);

/// ダイアログを開かず、決まったファイルを選んだことにする偽物
class _FakeFileService implements LocalFileService {
  _FakeFileService({this.picked = const []});

  List<PickedLocalFile> picked;
  final saved = <String, Uint8List>{};

  @override
  Future<List<PickedLocalFile>> pickFiles() async => picked;

  @override
  Future<bool> saveFile(String name, Uint8List bytes) async {
    saved[name] = bytes;
    return true;
  }
}

PickedLocalFile _file(String name, List<int> bytes, {int? size}) =>
    PickedLocalFile(
      name: name,
      size: size ?? bytes.length,
      readBytes: () async => Uint8List.fromList(bytes),
    );

InMemoryClassRepository _classes() =>
    InMemoryClassRepository(courses: [_course], classes: [_class1]);

void main() {
  group('リポジトリ', () {
    test('タイトルと本文で投稿でき、新しい順に並ぶ', () async {
      var time = DateTime(2026, 10, 9, 9);
      final repo = InMemoryClassRoomRepository(
        classRepository: _classes(),
        now: () => time,
      );

      await repo.addPost(
        classId: 'IS1A',
        author: kSystemUserName,
        title: '最初',
        body: '本文1',
      );
      time = time.add(const Duration(hours: 1));
      await repo.addPost(
        classId: 'IS1A',
        author: kSystemUserName,
        title: '次',
        body: '本文2',
      );

      final posts = await repo.posts('IS1A');
      expect(posts.map((p) => p.title), ['次', '最初']);
      expect(posts.first.author, kSystemUserName);
    });

    test('タイトルや本文が空・長すぎるときは投稿できない', () async {
      final repo = InMemoryClassRoomRepository(classRepository: _classes());

      expect(
        () => repo.addPost(
          classId: 'IS1A',
          author: kSystemUserName,
          title: ' ',
          body: '本文',
        ),
        throwsA(isA<InvalidClassRoomInputException>()),
      );
      expect(
        () => repo.addPost(
          classId: 'IS1A',
          author: kSystemUserName,
          title: 'タイトル',
          body: '',
        ),
        throwsA(isA<InvalidClassRoomInputException>()),
      );
      expect(
        () => repo.addPost(
          classId: 'IS1A',
          author: kSystemUserName,
          title: 'あ' * (kMaxPostTitleLength + 1),
          body: '本文',
        ),
        throwsA(isA<InvalidClassRoomInputException>()),
      );
    });

    test('登録されていないクラスには投稿できない', () async {
      final repo = InMemoryClassRoomRepository(classRepository: _classes());

      expect(
        () => repo.addPost(
          classId: 'NONE',
          author: kSystemUserName,
          title: 'タイトル',
          body: '本文',
        ),
        throwsA(isA<ClassRoomClassNotFoundException>()),
      );
    });
  });

  group('クラスルーム画面', () {
    Future<void> pumpRoom(
      WidgetTester tester,
      ClassRoomRepository repo, {
      VoidCallback? onOpenTimetable,
      LocalFileService? fileService,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ClassRoomScreen(
            schoolClass: _class1,
            courseName: '情報システム科',
            repository: repo,
            fileService: fileService ?? _FakeFileService(),
            onOpenTimetable: onOpenTimetable ?? () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('クラス名・掲示板・ファイル・時間割が表示される', (tester) async {
      await pumpRoom(
        tester,
        InMemoryClassRoomRepository(classRepository: _classes()),
      );

      expect(find.text('1年A組'), findsOneWidget);
      expect(find.text('掲示板'), findsOneWidget);
      expect(find.text('まだ投稿がありません'), findsOneWidget);
      expect(find.text('ファイル'), findsOneWidget);
      expect(find.text('時間割'), findsOneWidget);
    });

    testWidgets('タイトルと本文を入力して投稿すると、システムの名前で掲示板に出る', (tester) async {
      await pumpRoom(
        tester,
        InMemoryClassRoomRepository(classRepository: _classes()),
      );

      await tester.tap(find.byKey(kPostButtonKey));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(kPostTitleFieldKey), '明日の持ち物');
      await tester.enterText(find.byKey(kPostBodyFieldKey), '体操服を持ってきてください');
      await tester.tap(find.byKey(kPostSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('明日の持ち物'), findsOneWidget);
      expect(find.text('体操服を持ってきてください'), findsOneWidget);
      expect(find.text(kSystemUserName), findsOneWidget);
      expect(find.text('まだ投稿がありません'), findsNothing);
    });

    testWidgets('未入力のまま投稿しようとすると入力を促される', (tester) async {
      await pumpRoom(
        tester,
        InMemoryClassRoomRepository(classRepository: _classes()),
      );

      await tester.tap(find.byKey(kPostButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kPostSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('タイトルを入力してください'), findsOneWidget);
      expect(find.text('本文を入力してください'), findsOneWidget);
    });

    testWidgets('投稿を削除すると掲示板から消える', (tester) async {
      final repo = InMemoryClassRoomRepository(classRepository: _classes());
      await repo.addPost(
        classId: 'IS1A',
        author: kSystemUserName,
        title: '消す投稿',
        body: '本文',
      );
      await pumpRoom(tester, repo);

      await tester.tap(find.byTooltip('削除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('削除する'));
      await tester.pumpAndSettle();

      expect(find.text('消す投稿'), findsNothing);
      expect(find.text('まだ投稿がありません'), findsOneWidget);
    });

    testWidgets('時間割を押すと時間割へ移る動作が呼ばれる', (tester) async {
      var opened = 0;
      await pumpRoom(
        tester,
        InMemoryClassRoomRepository(classRepository: _classes()),
        onOpenTimetable: () => opened++,
      );

      await tester.tap(find.byKey(kTimetableButtonKey));
      await tester.pumpAndSettle();

      expect(opened, 1);
    });

    testWidgets('ファイルを押すとファイル画面が開く', (tester) async {
      await pumpRoom(
        tester,
        InMemoryClassRoomRepository(classRepository: _classes()),
      );

      await tester.tap(find.byKey(kFilesButtonKey));
      await tester.pumpAndSettle();

      expect(find.byType(ClassRoomFilesScreen), findsOneWidget);
      expect(find.textContaining('まだファイルがありません'), findsOneWidget);
    });
  });

  group('ファイル画面', () {
    Future<void> pumpFiles(
      WidgetTester tester,
      ClassRoomRepository repo,
      LocalFileService service,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ClassRoomFilesScreen(
            schoolClass: _class1,
            repository: repo,
            fileService: service,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('いろいろな種類のファイルをまとめてアップロードできる', (tester) async {
      final repo = InMemoryClassRoomRepository(classRepository: _classes());
      final service = _FakeFileService(
        picked: [
          _file('資料.pdf', [1, 2, 3]),
          _file('写真.png', [4, 5]),
          _file('成績.xlsx', [6]),
        ],
      );
      await pumpFiles(tester, repo, service);

      await tester.tap(find.byKey(kUploadButtonKey));
      await tester.pumpAndSettle();

      expect(find.text('資料.pdf'), findsOneWidget);
      expect(find.text('写真.png'), findsOneWidget);
      expect(find.text('成績.xlsx'), findsOneWidget);
      expect(find.textContaining('3件をアップロードしました'), findsOneWidget);
      expect((await repo.files('IS1A')).length, 3);
    });

    testWidgets('大きすぎるファイルは弾かれ、他のファイルは登録される', (tester) async {
      final repo = InMemoryClassRoomRepository(classRepository: _classes());
      final service = _FakeFileService(
        picked: [
          _file('巨大.zip', [1], size: kMaxClassFileBytes + 1),
          _file('小さい.txt', [1, 2]),
        ],
      );
      await pumpFiles(tester, repo, service);

      await tester.tap(find.byKey(kUploadButtonKey));
      await tester.pumpAndSettle();

      expect(find.text('小さい.txt'), findsOneWidget);
      expect(find.text('巨大.zip'), findsNothing);
      expect(find.textContaining('大きすぎます'), findsOneWidget);
    });

    testWidgets('ダウンロードすると保存先に中身が渡される', (tester) async {
      final repo = InMemoryClassRoomRepository(classRepository: _classes());
      await repo.addFile(
        classId: 'IS1A',
        name: '資料.pdf',
        bytes: Uint8List.fromList([9, 8, 7]),
        uploader: kSystemUserName,
      );
      final service = _FakeFileService();
      await pumpFiles(tester, repo, service);

      await tester.tap(find.byTooltip('ダウンロード'));
      await tester.pumpAndSettle();

      expect(service.saved['資料.pdf'], [9, 8, 7]);
    });

    testWidgets('ファイルを削除すると一覧から消える', (tester) async {
      final repo = InMemoryClassRoomRepository(classRepository: _classes());
      await repo.addFile(
        classId: 'IS1A',
        name: '消す.txt',
        bytes: Uint8List.fromList([1]),
        uploader: kSystemUserName,
      );
      await pumpFiles(tester, repo, _FakeFileService());

      await tester.tap(find.byTooltip('削除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('削除する'));
      await tester.pumpAndSettle();

      expect(find.text('消す.txt'), findsNothing);
    });
  });

  testWidgets('クラス一覧でクラスをタップするとクラスルームが開く', (tester) async {
    await tester.pumpWidget(
      NexusApp(
        subjectRepository: InMemorySubjectRepository(),
        classRepository: _classes(),
        localFileService: _FakeFileService(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('クラス'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1年A組'));
    await tester.pumpAndSettle();

    expect(find.byType(ClassRoomScreen), findsOneWidget);
    expect(find.text('掲示板'), findsOneWidget);
  });
}
