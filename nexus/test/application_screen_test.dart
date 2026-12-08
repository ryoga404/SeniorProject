import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/application/application_screen.dart';
import 'package:nexus/features/application/in_memory_application_repository.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/shell/mono_list_widgets.dart';

void main() {
  testWidgets('申請画面の新規申請ボタンはモノトーンテーマでレイアウトできる', (tester) async {
    final authRepository = InMemoryAuthRepository();
    await authRepository.createInitialAdmin(
      email: 'admin@example.com',
      password: 'password1',
    );
    final student = await authRepository.createUser(
      creatorRole: UserRole.admin,
      user: const NewUser(
        role: UserRole.student,
        email: 'student@example.com',
        lastName: '山田',
        firstName: '太郎',
        lastNameKana: 'やまだ',
        firstNameKana: 'たろう',
        number: 'S001',
        gender: '男性',
        address: '群馬県太田市1-2-3',
        birthDate: '20050401',
        phone2: '09012345678',
      ),
    );
    final session = AuthSession(authRepository);
    await session.loginWithEmail(student.email);

    await tester.pumpWidget(
      MaterialApp(
        theme: monoScreenTheme(ThemeData(useMaterial3: true)),
        home: ApplicationScreen(
          repository: InMemoryApplicationRepository(),
          session: session,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('新規申請'), findsOneWidget);
  });
}
