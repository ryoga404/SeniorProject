import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _email = 'admin@example.com';
const _password = 'password123';

void main() {
  group('ログイン状態の保持（AuthSession）', () {
    late InMemoryAuthRepository repository;
    late InMemorySessionStore store;

    setUp(() {
      repository = InMemoryAuthRepository();
      store = InMemorySessionStore();
    });

    test('ログインするとユーザーIDが保存され、アプリを開き直してもログインしたまま', () async {
      final first = AuthSession(repository, store: store);
      await first.initialize();
      await first.setUpAdmin(_email, _password);
      expect(await store.load(), first.currentUser!.id);

      // アプリを閉じて開き直した状態（新しい AuthSession）
      final second = AuthSession(repository, store: store);
      await second.initialize();

      expect(second.ready, isTrue);
      expect(second.needsSetup, isFalse);
      expect(second.currentUser?.id, first.currentUser!.id);
      expect(second.currentUser?.email, _email);
    });

    test('メールアドレスでのログインでも保存される', () async {
      await repository.createInitialAdmin(email: _email, password: _password);

      final session = AuthSession(repository, store: store);
      await session.initialize();
      expect(session.currentUser, isNull);

      await session.loginWithEmail(_email);
      expect(await store.load(), session.currentUser!.id);
    });

    test('ログアウトすると忘れ、開き直したときはログイン画面になる', () async {
      final first = AuthSession(repository, store: store);
      await first.initialize();
      await first.setUpAdmin(_email, _password);

      first.logout();
      expect(first.currentUser, isNull);
      expect(await store.load(), isNull);

      final second = AuthSession(repository, store: store);
      await second.initialize();
      expect(second.currentUser, isNull);
    });

    test('覚えていたユーザーがもういないときは復元せず、保存も消える', () async {
      await repository.createInitialAdmin(email: _email, password: _password);
      await store.save('U-already-deleted');

      final session = AuthSession(repository, store: store);
      await session.initialize();

      expect(session.currentUser, isNull);
      expect(await store.load(), isNull);
    });

    test('ユーザーが1人もいないときは、覚えていても初期設定から始まる', () async {
      await store.save('U-stale');

      final session = AuthSession(repository, store: store);
      await session.initialize();

      expect(session.needsSetup, isTrue);
      expect(session.currentUser, isNull);
    });

    test('保存先を渡さないときは、開き直すとログアウトしている', () async {
      final first = AuthSession(repository);
      await first.initialize();
      await first.setUpAdmin(_email, _password);
      expect(first.currentUser, isNotNull);

      final second = AuthSession(repository);
      await second.initialize();
      expect(second.currentUser, isNull);
    });
  });

  group('SharedPreferencesSessionStore', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('保存・取得・削除ができる', () async {
      const store = SharedPreferencesSessionStore();
      expect(await store.load(), isNull);

      await store.save('U123');
      expect(await store.load(), 'U123');

      await store.clear();
      expect(await store.load(), isNull);
    });

    test('端末に保存された値を、新しいインスタンスからも読める', () async {
      await const SharedPreferencesSessionStore().save('U456');

      expect(await const SharedPreferencesSessionStore().load(), 'U456');
    });
  });
}
