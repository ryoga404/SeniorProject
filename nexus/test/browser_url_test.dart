import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/shell/app_sidebar.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/timetable/timetable_screen.dart';
import 'package:nexus/main.dart';

/// ブラウザの戻る・進むと同じ知らせを送る
Future<void> _browserGo(WidgetTester tester, String path) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.navigation.name,
    SystemChannels.navigation.codec.encodeMethodCall(
      MethodCall('pushRouteInformation', {'location': path, 'state': null}),
    ),
    (_) {},
  );
  await tester.pumpAndSettle();
}

/// アプリがブラウザに伝えたURLを集める
List<String> _recordUrls(WidgetTester tester) {
  final urls = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.navigation,
    (call) async {
      if (call.method == 'routeInformationUpdated') {
        urls.add((call.arguments as Map)['uri'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.navigation,
      null,
    ),
  );
  return urls;
}

void _usePcViewport(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1200, 800);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('画面を開くとURLが変わり、戻る・進むで切り替わる', (tester) async {
    _usePcViewport(tester);
    final urls = _recordUrls(tester);
    await tester.pumpWidget(
      NexusApp(subjectRepository: InMemorySubjectRepository()),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(AppSidebar),
        matching: find.text('時間割'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TimetableScreen), findsOneWidget);
    expect(urls.last, '/timetable');

    await _browserGo(tester, '/');
    expect(find.byType(TimetableScreen), findsNothing);

    await _browserGo(tester, '/timetable');
    expect(find.byType(TimetableScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('URLを直接開くと、その画面が出る', (tester) async {
    _usePcViewport(tester);
    tester.platformDispatcher.defaultRouteNameTestValue = '/timetable';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);

    await tester.pumpWidget(
      NexusApp(subjectRepository: InMemorySubjectRepository()),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TimetableScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
