import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'auth_repository.dart';
import 'institution.dart';
import 'mono_form_theme.dart';

const Key kInstitutionCodeInputKey = ValueKey('institution_code_input');
const Key kInstitutionCodeSubmitKey = ValueKey('institution_code_submit');
const Key kInstitutionCodeTableKey = ValueKey('institution_code_table');
Key institutionCodeAutofillKey(String code) =>
    ValueKey('institution_code_autofill_$code');

class InstitutionCodeScreen extends StatefulWidget {
  const InstitutionCodeScreen({
    super.key,
    required this.onVerifyCode,
    required this.onLoadInstitutions,
  });

  final Future<Institution?> Function(String code) onVerifyCode;
  final Future<List<Institution>> Function() onLoadInstitutions;

  @override
  State<InstitutionCodeScreen> createState() => _InstitutionCodeScreenState();
}

class _InstitutionCodeScreenState extends State<InstitutionCodeScreen> {
  final _formKey = GlobalKey<FormState>();
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final code = normalizeInstitutionCode(_code.text);
    if (code.isEmpty) {
      setState(() => _error = '教育機関コードを入力してください');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final verified = await widget.onVerifyCode(code);
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (verified == null) {
          _error = '教育機関コードを確認してください';
        }
      });
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'サーバーに接続できませんでした。時間をおいて再度お試しください';
      });
    }
  }

  Future<void> _showInstitutionCodeTable() async {
    final selectedCode = await showDialog<String>(
      context: context,
      builder: (_) => _InstitutionCodeTableDialog(
        onLoadInstitutions: widget.onLoadInstitutions,
      ),
    );
    if (!mounted || selectedCode == null) return;
    _code.value = TextEditingValue(
      text: selectedCode,
      selection: TextSelection.collapsed(offset: selectedCode.length),
    );
    setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = monoFormTheme(Theme.of(context));
    final dark = theme.brightness == Brightness.dark;
    final surface = dark
        ? theme.colorScheme.surfaceContainerHigh
        : Colors.white;
    final borderColor = dark ? theme.colorScheme.outlineVariant : kMonoLine;
    final muted = dark ? theme.colorScheme.onSurfaceVariant : kMonoGrey;

    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: dark ? theme.colorScheme.surface : kMonoBackground,
        body: SafeArea(
          child: Stack(
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 480;
                  return SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 16 : 24,
                      vertical: 28,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: (constraints.maxHeight - 56).clamp(
                          0.0,
                          double.infinity,
                        ),
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: Container(
                            padding: EdgeInsets.all(compact ? 22 : 32),
                            decoration: BoxDecoration(
                              color: surface,
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(color: borderColor),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x0A000000),
                                  blurRadius: 28,
                                  offset: Offset(0, 12),
                                ),
                              ],
                            ),
                            child: Form(
                              key: _formKey,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Center(
                                    child: Container(
                                      width: 76,
                                      height: 76,
                                      decoration: BoxDecoration(
                                        color: dark
                                            ? theme
                                                  .colorScheme
                                                  .surfaceContainerHighest
                                            : kMonoSoft,
                                        borderRadius: BorderRadius.circular(22),
                                      ),
                                      child: Center(
                                        child: Image.asset(
                                          'assets/icon/icon_toka.png',
                                          height: 58,
                                          cacheWidth:
                                              (58 *
                                                      MediaQuery.devicePixelRatioOf(
                                                        context,
                                                      ))
                                                  .ceil(),
                                          fit: BoxFit.contain,
                                          semanticLabel: 'NEXUS',
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'NEXUS',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 2,
                                        ),
                                  ),
                                  const SizedBox(height: 20),
                                  Text(
                                    '教育機関コード',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    '所属する教育機関のコードを入力してください',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: muted,
                                      height: 1.5,
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  TextFormField(
                                    key: kInstitutionCodeInputKey,
                                    controller: _code,
                                    enabled: !_busy,
                                    textCapitalization:
                                        TextCapitalization.characters,
                                    textInputAction: TextInputAction.done,
                                    onFieldSubmitted: (_) => _submit(),
                                    inputFormatters: [
                                      FilteringTextInputFormatter.allow(
                                        RegExp('[a-zA-Z0-9]'),
                                      ),
                                    ],
                                    decoration: const InputDecoration(
                                      labelText: '教育機関コード',
                                      prefixIcon: Icon(
                                        Icons.account_balance_outlined,
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.all(
                                          Radius.circular(12),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (_error != null) ...[
                                    const SizedBox(height: 12),
                                    Text(
                                      _error!,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: theme.colorScheme.error,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 24),
                                  FilledButton(
                                    key: kInstitutionCodeSubmitKey,
                                    onPressed: _busy ? null : _submit,
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size.fromHeight(52),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                    ),
                                    child: _busy
                                        ? SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.2,
                                              color:
                                                  theme.colorScheme.onPrimary,
                                            ),
                                          )
                                        : const Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Text('次へ'),
                                              SizedBox(width: 8),
                                              Icon(
                                                Icons.arrow_forward_rounded,
                                                size: 18,
                                              ),
                                            ],
                                          ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              Positioned(
                top: 4,
                right: 8,
                child: IconButton(
                  key: kInstitutionCodeTableKey,
                  tooltip: '教育機関コード対応表',
                  onPressed: _busy ? null : _showInstitutionCodeTable,
                  icon: const Icon(Icons.help_outline_rounded),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InstitutionCodeTableDialog extends StatefulWidget {
  const _InstitutionCodeTableDialog({required this.onLoadInstitutions});

  final Future<List<Institution>> Function() onLoadInstitutions;

  @override
  State<_InstitutionCodeTableDialog> createState() =>
      _InstitutionCodeTableDialogState();
}

class _InstitutionCodeTableDialogState
    extends State<_InstitutionCodeTableDialog> {
  late Future<List<Institution>> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.onLoadInstitutions();
  }

  void _reload() {
    setState(() {
      _future = widget.onLoadInstitutions();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        Icons.account_balance_outlined,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '教育機関コード',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '所属する学校を選択してください',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '閉じる',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                FutureBuilder<List<Institution>>(
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    if (snapshot.hasError) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '教育機関の一覧を読み込めませんでした',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: colors.error),
                            ),
                            const SizedBox(height: 12),
                            FilledButton.tonal(
                              onPressed: _reload,
                              child: const Text('再試行'),
                            ),
                          ],
                        ),
                      );
                    }
                    final items = snapshot.data ?? const [];
                    if (items.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          '登録されている教育機関がありません',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      );
                    }
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (int i = 0; i < items.length; i++) ...[
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: colors.outlineVariant),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  items[i].name,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      items[i].code,
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.6,
                                          ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: FilledButton.tonalIcon(
                                    key: institutionCodeAutofillKey(
                                      items[i].code,
                                    ),
                                    onPressed: () =>
                                        Navigator.pop(context, items[i].code),
                                    icon: const Icon(
                                      Icons.input_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('このコードを入力'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (i != items.length - 1) const SizedBox(height: 12),
                        ],
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
