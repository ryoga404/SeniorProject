import 'package:flutter/material.dart';

import '../class_room/local_file_service.dart';
import 'auth_repository.dart';
import 'password_confirmation_screen.dart';
import 'mono_form_theme.dart';
import 'user.dart';
import 'user_csv.dart';

/// テスト用のキー
const Key kCsvTemplateKey = ValueKey('user_csv_template');
const Key kCsvPickKey = ValueKey('user_csv_pick');
const Key kCsvImportKey = ValueKey('user_csv_import');
const Key kCsvSummaryKey = ValueKey('user_csv_summary');
const Key kCsvResultKey = ValueKey('user_csv_result');
const Key kCsvErrorKey = ValueKey('user_csv_error');

/// 「CSV一括登録」タブ。学生アカウントだけを、CSVファイルからまとめて作る。
///
/// 流れ: ひな形をダウンロード → 記入して保存（UTF-8） → ファイルを選ぶ →
/// 内容を確認（エラーの行は理由つきで出る） → 登録できる行だけを登録する。
/// 入力チェックは、1人ずつ作る画面と同じ。すでに登録されているメールアドレス・学籍番号と重なる行は、
/// 登録するときに分かり、その行だけが失敗として出る（ほかの行は登録される）。
class UserCsvImportView extends StatefulWidget {
  const UserCsvImportView({
    super.key,
    required this.repository,
    required this.creator,
    this.fileService = const FilePickerLocalFileService(),
  });

  final AuthRepository repository;

  /// 作る人（ログイン中のユーザー）
  final AppUser creator;

  /// CSVを選ぶ・ひな形を保存する窓口（テストでは偽物に差し替える）
  final LocalFileService fileService;

  @override
  State<UserCsvImportView> createState() => _UserCsvImportViewState();
}

/// 登録に失敗した行
class _ImportFailure {
  const _ImportFailure(this.row, this.message);

  final StudentCsvRow row;
  final String message;
}

class _UserCsvImportViewState extends State<UserCsvImportView> {
  String? _fileName;
  StudentCsvResult? _parsed;
  bool _busy = false;

  /// 登録中の進捗（処理した人数 / 登録する人数）
  int _progress = 0;
  int _progressTotal = 0;

  /// 直前の登録の結果
  int? _createdCount;
  List<_ImportFailure> _failures = const [];

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveTemplate() async {
    try {
      final saved = await widget.fileService.saveFile(
        'students_template.csv',
        studentCsvTemplateBytes(),
      );
      if (saved) _snack('ひな形を保存しました');
    } catch (_) {
      _snack('ひな形を保存できませんでした');
    }
  }

  Future<void> _pick() async {
    if (_busy) return;
    try {
      final picked = await widget.fileService.pickFiles();
      if (picked.isEmpty) return;
      final file = picked.first;
      // 大きいファイルは、読み込む前にサイズで弾く
      if (file.size > kMaxStudentCsvBytes) {
        setState(() {
          _fileName = file.name;
          _parsed = StudentCsvResult(
            fatalError:
                'ファイルが大きすぎます（${kMaxStudentCsvBytes ~/ (1024 * 1024)}MB以内にしてください）',
          );
          _createdCount = null;
          _failures = const [];
        });
        return;
      }
      final bytes = await file.readBytes();
      if (!mounted) return;
      setState(() {
        _fileName = file.name;
        _parsed = parseStudentCsvBytes(bytes);
        _createdCount = null;
        _failures = const [];
      });
    } catch (_) {
      _snack('ファイルを読み込めませんでした');
    }
  }

  Future<void> _import() async {
    final parsed = _parsed;
    if (_busy || parsed == null) return;
    final rows = parsed.validRows;
    if (rows.isEmpty) return;

    if (widget.creator.role.isAdmin) {
      final confirmed = await requestPasswordConfirmation(
        context,
        repository: widget.repository,
        userId: widget.creator.id,
        message: 'ユーザーを一括作成するため、管理者パスワードを入力してください',
      );
      if (!mounted || !confirmed) return;
    }

    setState(() {
      _busy = true;
      _progress = 0;
      _progressTotal = rows.length;
    });
    var created = 0;
    final failures = <_ImportFailure>[];
    for (final row in rows) {
      try {
        await widget.repository.createUser(
          creatorRole: widget.creator.role,
          user: row.user!,
        );
        created++;
      } on AuthException catch (e) {
        failures.add(_ImportFailure(row, e.message));
      } catch (_) {
        failures.add(_ImportFailure(row, '登録できませんでした'));
      }
      // 画面を固めないよう進捗を更新し、描画の機会を渡す
      if (!mounted) return;
      setState(() => _progress = created + failures.length);
      await Future<void>.delayed(Duration.zero);
      if (!mounted) return;
    }
    setState(() {
      _busy = false;
      _createdCount = created;
      _failures = failures;
      // 登録した行は、もう一度登録しないよう、確認の表示から外す（失敗した行とエラーの行は残す）
      final failedLines = {for (final f in failures) f.row.line};
      _parsed = StudentCsvResult(
        rows: [
          for (final row in parsed.rows)
            if (!row.isValid || failedLines.contains(row.line)) row,
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = MonoPalette.of(context);
    final parsed = _parsed;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '学生アカウントの一括登録',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: p.ink,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'CSVで登録できるのは学生だけです（教員・管理者は「単一ユーザー」から作成）',
                style: theme.textTheme.bodySmall?.copyWith(color: p.grey),
              ),
              const SizedBox(height: 8),
              for (final line in const [
                'ひな形をダウンロードして記入し、UTF-8のCSVで保存する（列名に「必須」「任意」とあります）',
                '1行目はヘッダー、2行目から学生1人を、1行ずつ記入する（列の順番は自由）',
                '住所は郵便番号・都道府県・市区町村・番地以降の4列に分ける（都道府県は「群馬県」のように県まで）',
                '性別は「男性」「女性」、生年月日は 20050401 の8桁（2005/4/1 も可）',
                '学籍番号・電話番号は、先頭の0が消えないよう文字列で入力する',
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '・',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: p.grey,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          line,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: p.grey,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: kCsvTemplateKey,
                    onPressed: _busy ? null : _saveTemplate,
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('ひな形をダウンロード'),
                  ),
                  FilledButton.tonalIcon(
                    key: kCsvPickKey,
                    onPressed: _busy ? null : _pick,
                    icon: const Icon(Icons.upload_file_outlined),
                    label: const Text('CSVファイルを選ぶ'),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_createdCount != null) ...[
          const SizedBox(height: 16),
          _buildResult(theme),
        ],
        if (parsed != null) ...[
          const SizedBox(height: 16),
          if (_fileName != null)
            Text('選んだファイル: $_fileName', style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          if (parsed.fatalError != null)
            Text(
              parsed.fatalError!,
              key: kCsvErrorKey,
              style: TextStyle(color: theme.colorScheme.error),
            )
          else
            ..._buildPreview(theme, parsed),
        ],
      ],
    );
  }

  Widget _buildResult(ThemeData theme) {
    final failures = _failures;
    return Card(
      key: kCsvResultKey,
      color: failures.isEmpty
          ? theme.colorScheme.secondaryContainer
          : theme.colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              failures.isEmpty
                  ? '$_createdCount人の学生アカウントを登録しました'
                  : '$_createdCount人を登録しました。${failures.length}人は登録できませんでした',
              style: theme.textTheme.titleSmall,
            ),
            for (final failure in failures)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${failure.row.line}行目 ${failure.row.label}: ${failure.message}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildPreview(ThemeData theme, StudentCsvResult parsed) {
    final valid = parsed.validRows;
    final errors = parsed.errorRows;
    final failedLines = {for (final f in _failures) f.row.line};
    return [
      Text(
        '登録できる行: ${valid.length}件　エラーの行: ${errors.length}件',
        key: kCsvSummaryKey,
        style: theme.textTheme.titleSmall,
      ),
      if (errors.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(
          'エラーの行は登録されません。CSVを直して選び直してください',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
      const SizedBox(height: 12),
      FilledButton(
        key: kCsvImportKey,
        onPressed: _busy || valid.isEmpty ? null : _import,
        child: _busy
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Text('登録中 $_progress / $_progressTotal'),
                ],
              )
            : Text('${valid.length}人を登録する'),
      ),
      const SizedBox(height: 8),
      for (final row in errors)
        ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
          title: Text('${row.line}行目'),
          subtitle: Text(
            row.error!,
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
      for (final row in valid)
        ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: Icon(
            failedLines.contains(row.line)
                ? Icons.warning_amber_outlined
                : Icons.check_circle_outline,
          ),
          title: Text(row.label, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${row.user!.number} ・ ${row.user!.email}',
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
  }
}
