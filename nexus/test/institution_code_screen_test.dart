import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/institution.dart';
import 'package:nexus/features/auth/institution_code_screen.dart';

void main() {
  const sampleInstitutions = [
    Institution(code: 'EDCKCS01', name: 'KCS北九州情報専門学校'),
    Institution(code: 'EDCKCS02', name: 'KCS福岡情報専門学校'),
  ];

  group('InstitutionCodeScreen', () {
    testWidgets('小文字入力でも大文字に正規化して検証し、有効なら通過する', (tester) async {
      String? receivedCode;
      await tester.pumpWidget(
        MaterialApp(
          home: InstitutionCodeScreen(
            onVerifyCode: (code) async {
              receivedCode = code;
              return sampleInstitutions.first;
            },
            onLoadInstitutions: () async => sampleInstitutions,
          ),
        ),
      );

      await tester.enterText(find.byKey(kInstitutionCodeInputKey), 'edckcs01');
      await tester.tap(find.byKey(kInstitutionCodeSubmitKey));
      await tester.pumpAndSettle();

      expect(receivedCode, 'EDCKCS01');
      expect(find.text('教育機関コードを確認してください'), findsNothing);
    });

    testWidgets('無効なコードではエラーメッセージを表示する', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: InstitutionCodeScreen(
            onVerifyCode: (_) async => null,
            onLoadInstitutions: () async => sampleInstitutions,
          ),
        ),
      );

      await tester.enterText(find.byKey(kInstitutionCodeInputKey), 'UNKNOWN1');
      await tester.tap(find.byKey(kInstitutionCodeSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('教育機関コードを確認してください'), findsOneWidget);
    });

    testWidgets('通信エラー時はサーバー接続エラーを表示して再試行できる', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: InstitutionCodeScreen(
            onVerifyCode: (_) async => throw Exception('network error'),
            onLoadInstitutions: () async => sampleInstitutions,
          ),
        ),
      );

      await tester.enterText(find.byKey(kInstitutionCodeInputKey), 'EDCKCS01');
      await tester.tap(find.byKey(kInstitutionCodeSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('サーバーに接続できませんでした。時間をおいて再度お試しください'), findsOneWidget);
    });

    testWidgets('AuthException の場合はサーバーのメッセージを表示する', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: InstitutionCodeScreen(
            onVerifyCode: (_) async =>
                throw const InvalidUserInputException('教育機関コードを入力してください'),
            onLoadInstitutions: () async => sampleInstitutions,
          ),
        ),
      );

      await tester.enterText(find.byKey(kInstitutionCodeInputKey), 'EDCKCS01');
      await tester.tap(find.byKey(kInstitutionCodeSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('教育機関コードを入力してください'), findsOneWidget);
    });

    testWidgets('対応表ダイアログで一覧を読み込み・失敗時の再試行・自動入力ができる', (tester) async {
      var attempt = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: InstitutionCodeScreen(
            onVerifyCode: (_) async => sampleInstitutions[1],
            onLoadInstitutions: () async {
              attempt++;
              if (attempt == 1) {
                throw Exception('temporary error');
              }
              return sampleInstitutions;
            },
          ),
        ),
      );

      await tester.tap(find.byKey(kInstitutionCodeTableKey));
      await tester.pumpAndSettle();

      expect(find.text('教育機関の一覧を読み込めませんでした'), findsOneWidget);
      await tester.tap(find.text('再試行'));
      await tester.pumpAndSettle();

      expect(find.text('KCS北九州情報専門学校'), findsOneWidget);
      expect(find.text('KCS福岡情報専門学校'), findsOneWidget);

      await tester.tap(find.byKey(institutionCodeAutofillKey('EDCKCS02')));
      await tester.pumpAndSettle();

      final field = tester.widget<TextFormField>(
        find.byKey(kInstitutionCodeInputKey),
      );
      expect(field.controller?.text, 'EDCKCS02');
    });
  });
}
