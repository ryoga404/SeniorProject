import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/user.dart';
import 'package:nexus/features/auth/user_edit_screen.dart';
import 'package:nexus/features/auth/user_list_screen.dart';

NewUser _student({
  String email = 'student@example.com',
  String number = 'S001',
  String lastName = '山田',
  String firstName = '太郎',
}) => NewUser(
  role: UserRole.student,
  email: email,
  lastName: lastName,
  firstName: firstName,
  lastNameKana: 'やまだ',
  firstNameKana: 'たろう',
  number: number,
  gender: '男性',
  address: '群馬県太田市1-2-3',
  birthDate: '20050401',
  phone2: '09012345678',
);

NewUser _teacher({
  UserRole role = UserRole.teacher,
  String email = 'teacher@example.com',
  String number = 'T001',
  String lastName = '佐藤',
  String firstName = '先生',
}) => NewUser(
  role: role,
  email: email,
  password: 'password1',
  lastName: lastName,
  firstName: firstName,
  lastNameKana: 'さとう',
  firstNameKana: 'せんせい',
  number: number,
  gender: '女性',
  address: '群馬県太田市4-5-6',
  birthDate: '19800315',
  phone2: '08011112222',
);

void main() {
  group('updateUser リポジトリ契約テスト', () {
    void testUpdateUser(
      String label,
      Future<AuthRepository> Function() openRepo,
    ) {
      group(label, () {
        late AuthRepository repo;
        late AppUser admin;
        late AppUser teacher;
        late AppUser student;

        setUp(() async {
          repo = await openRepo();
          admin = await repo.createInitialAdmin(
            email: 'admin@example.com',
            password: 'password1',
          );
          teacher = await repo.createUser(
            creatorRole: UserRole.admin,
            user: _teacher(),
          );
          student = await repo.createUser(
            creatorRole: UserRole.admin,
            user: _student(),
          );
        });

        test('学生の情報を更新できる（自己重複にならず反映される）', () async {
          final updated = await repo.updateUser(
            userId: student.id,
            updaterRole: UserRole.admin,
            data: const UpdateUserData(
              role: UserRole.student,
              email: 'student@example.com', // 変更なし
              number: 'S001', // 変更なし
              lastName: '鈴木',
              firstName: '次郎',
              lastNameKana: 'すずき',
              firstNameKana: 'じろう',
              gender: '男性',
              address: '東京都新宿区1-1-1',
              birthDate: '20050401',
              phone2: '09099998888',
            ),
          );

          expect(updated.displayName, '鈴木 次郎');
          expect(updated.email, 'student@example.com');
          expect(updated.number, 'S001');

          final profile = await repo.profile(student.id);
          expect(profile.fullName, '鈴木 次郎');
          expect(profile.address, '東京都新宿区1-1-1');
          expect(profile.phone2, '09099998888');
        });

        test('他人が使っているメールアドレスに変更しようとすると DuplicateEmailException', () async {
          expect(
            () => repo.updateUser(
              userId: student.id,
              updaterRole: UserRole.admin,
              data: const UpdateUserData(
                role: UserRole.student,
                email: 'teacher@example.com', // teacher が既に使用
                number: 'S001',
                lastName: '山田',
                firstName: '太郎',
                lastNameKana: 'やまだ',
                firstNameKana: 'たろう',
                address: '群馬県太田市1-2-3',
                birthDate: '20050401',
                phone2: '09012345678',
              ),
            ),
            throwsA(isA<DuplicateEmailException>()),
          );
        });

        test('他人が使っている学籍番号に変更しようとすると DuplicateUserNumberException', () async {
          // 別の学生を作成
          await repo.createUser(
            creatorRole: UserRole.admin,
            user: _student(email: 'other@example.com', number: 'S002'),
          );

          expect(
            () => repo.updateUser(
              userId: student.id,
              updaterRole: UserRole.admin,
              data: const UpdateUserData(
                role: UserRole.student,
                email: 'student@example.com',
                number: 'S002', // other が使用中
                lastName: '山田',
                firstName: '太郎',
                lastNameKana: 'やまだ',
                firstNameKana: 'たろう',
                address: '群馬県太田市1-2-3',
                birthDate: '20050401',
                phone2: '09012345678',
              ),
            ),
            throwsA(isA<DuplicateUserNumberException>()),
          );
        });

        test('教員の職種ロールを変更できる', () async {
          final updated = await repo.updateUser(
            userId: teacher.id,
            updaterRole: UserRole.admin,
            data: const UpdateUserData(
              role: UserRole.seniorTeacher, // teacher -> seniorTeacher
              email: 'teacher@example.com',
              number: 'T001',
              lastName: '佐藤',
              firstName: '先生',
              lastNameKana: 'さとう',
              firstNameKana: 'せんせい',
              address: '群馬県太田市4-5-6',
              birthDate: '19800315',
              phone2: '08011112222',
            ),
          );

          expect(updated.role, UserRole.seniorTeacher);
          final profile = await repo.profile(teacher.id);
          expect(profile.user.role, UserRole.seniorTeacher);
        });

        test('パスワード空欄なら既存パスワードを維持し、入力時は新パスワードに更新される', () async {
          // 空欄で更新
          await repo.updateUser(
            userId: teacher.id,
            updaterRole: UserRole.admin,
            data: const UpdateUserData(
              role: UserRole.teacher,
              email: 'teacher@example.com',
              password: '', // 空欄
              number: 'T001',
              lastName: '佐藤',
              firstName: '先生',
              lastNameKana: 'さとう',
              firstNameKana: 'せんせい',
              address: '群馬県太田市4-5-6',
              birthDate: '19800315',
              phone2: '08011112222',
            ),
          );
          // 既存パスワードで認証成功
          expect(
            await repo.confirmPassword(
              userId: teacher.id,
              password: 'password1',
            ),
            isTrue,
          );

          // 新しいパスワードで更新
          await repo.updateUser(
            userId: teacher.id,
            updaterRole: UserRole.admin,
            data: const UpdateUserData(
              role: UserRole.teacher,
              email: 'teacher@example.com',
              password: 'newPassword99', // 新パスワード
              number: 'T001',
              lastName: '佐藤',
              firstName: '先生',
              lastNameKana: 'さとう',
              firstNameKana: 'せんせい',
              address: '群馬県太田市4-5-6',
              birthDate: '19800315',
              phone2: '08011112222',
            ),
          );
          // 旧パスワードは失敗、新パスワードは成功
          expect(
            await repo.confirmPassword(
              userId: teacher.id,
              password: 'password1',
            ),
            isFalse,
          );
          expect(
            await repo.confirmPassword(
              userId: teacher.id,
              password: 'newPassword99',
            ),
            isTrue,
          );
        });
      });
    }

    testUpdateUser(
      'InMemoryAuthRepository',
      () async => InMemoryAuthRepository(),
    );
  });

  group('UserEditScreen & UserListScreen 画面連携テスト', () {
    late InMemoryAuthRepository repo;
    late AppUser admin;
    late AppUser student;

    setUp(() async {
      repo = InMemoryAuthRepository();
      admin = await repo.createInitialAdmin(
        email: 'admin@example.com',
        password: 'password1',
      );
      student = await repo.createUser(
        creatorRole: UserRole.admin,
        user: _student(),
      );
    });

    testWidgets('詳細シートから編集画面を開き、姓を変更して保存できる', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: UserListScreen(repository: repo, currentUser: admin),
        ),
      );
      await tester.pumpAndSettle();

      // 学生カードをタップして詳細シートを開く
      await tester.tap(find.byKey(userListTileKey(student.id)));
      await tester.pumpAndSettle();

      // 編集ボタンをタップ
      expect(find.byKey(kUserListEditButtonKey), findsOneWidget);
      await tester.tap(find.byKey(kUserListEditButtonKey));
      await tester.pumpAndSettle();

      // 編集画面が開いていることを確認
      expect(find.text('山田 太郎 を編集'), findsOneWidget);
      expect(find.byKey(kEditUserLastNameKey), findsOneWidget);

      // 姓を「鈴木」に変更
      await tester.enterText(find.byKey(kEditUserLastNameKey), '鈴木');
      await tester.pumpAndSettle();

      // 保存ボタンまでスクロールしてタップ
      await tester.ensureVisible(find.byKey(kEditUserSubmitKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kEditUserSubmitKey));
      await tester.pumpAndSettle();

      // 一覧画面に戻り、「鈴木 太郎」が表示されることを確認
      expect(find.text('鈴木 太郎'), findsOneWidget);
      expect(find.text('ユーザー情報を更新しました'), findsOneWidget);
    });

    testWidgets('管理者名を変更して保存できる', (tester) async {
      AppUser? updatedCurrentUser;
      await tester.pumpWidget(
        MaterialApp(
          home: UserListScreen(
            repository: repo,
            currentUser: admin,
            onUserUpdated: (user) => updatedCurrentUser = user,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(userListTileKey(admin.id)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kUserListEditButtonKey));
      await tester.pumpAndSettle();

      expect(find.byKey(kEditUserDisplayNameKey), findsOneWidget);
      expect(find.byKey(kEditUserGenderKey), findsOneWidget);
      expect(find.byKey(kEditUserAddressKey), findsOneWidget);
      await tester.enterText(find.byKey(kEditUserDisplayNameKey), '管理者 新名');
      await tester.enterText(find.byKey(kEditUserAddressKey), '東京都港区1-2-3');
      await tester.enterText(find.byKey(kEditUserPhone2Key), '09012345678');
      await tester.ensureVisible(find.byKey(kEditUserSubmitKey));
      await tester.tap(find.byKey(kEditUserSubmitKey));
      await tester.pumpAndSettle();

      expect(find.text('管理者 新名'), findsOneWidget);
      expect(
        (await repo.allUsers())
            .singleWhere((user) => user.id == admin.id)
            .displayName,
        '管理者 新名',
      );
      expect(updatedCurrentUser?.displayName, '管理者 新名');
      final profile = await repo.profile(admin.id);
      expect(profile.address, '東京都港区1-2-3');
      expect(profile.phone2, '09012345678');
    });
  });
}
