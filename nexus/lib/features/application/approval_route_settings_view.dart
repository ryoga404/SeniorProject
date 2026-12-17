import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
import 'application.dart';
import 'application_repository.dart';

/// テスト用のキー
const Key kApprovalRouteTypeKey = ValueKey('approval_route_type');
const Key kApprovalRouteAddStepKey = ValueKey('approval_route_add_step');
const Key kApprovalRouteSaveKey = ValueKey('approval_route_save');

/// 次数 [step]（1から）の、ロール [roleId] を選ぶチップのキー
Key approvalRouteChipKey(int step, String roleId) =>
    ValueKey('approval_route_chip_${step}_$roleId');

/// 次数 [step]（1から）を消すボタンのキー
Key approvalRouteRemoveStepKey(int step) =>
    ValueKey('approval_route_remove_$step');

/// 設定画面の「承認ルート」タブ。管理者が、申請の種類ごとに承認の次数と、
/// 各次数を承認できるロールを決める。
///
/// 保存すると新しい版になり、すでに提出された申請は提出時のルートのまま進む。
/// 同じ人が複数の次数を続けて承認することはできない（別の人が次の次数を承認する）。
class ApprovalRouteSettingsView extends StatefulWidget {
  const ApprovalRouteSettingsView({
    super.key,
    required this.repository,
    required this.actorUserId,
    this.onBeforeSave,
  });

  final ApplicationRepository repository;

  /// 保存する人（管理者）のユーザーID
  final String actorUserId;

  final Future<bool> Function()? onBeforeSave;

  @override
  State<ApprovalRouteSettingsView> createState() =>
      _ApprovalRouteSettingsViewState();
}

class _ApprovalRouteSettingsViewState extends State<ApprovalRouteSettingsView> {
  String _typeId = ApplicationType.all.first.value;

  /// 編集中の次数ごとのロールID（先頭が1次）。読み込み中は null
  List<Set<String>>? _steps;
  int _version = 1;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _steps = null;
      _error = null;
    });
    try {
      final route = await widget.repository.approvalRoute(_typeId);
      if (!mounted) return;
      setState(() {
        _version = route.version;
        _steps = [for (final step in route.steps) step.roleIds.toSet()];
      });
    } on ApplicationPermissionException catch (e) {
      if (!mounted) return;
      setState(() {
        _steps = [<String>{}];
        _error = e.message;
      });
    }
  }

  void _toggle(int index, String roleId, bool selected) {
    setState(() {
      final roles = _steps![index];
      if (selected) {
        roles.add(roleId);
      } else {
        roles.remove(roleId);
      }
    });
  }

  Future<void> _save() async {
    final steps = _steps;
    if (steps == null || _saving) return;
    final beforeSave = widget.onBeforeSave;
    if (beforeSave != null && !await beforeSave()) return;
    if (!mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.saveApprovalRoute(
        typeId: _typeId,
        stepRoles: [
          for (final roles in steps)
            // 表示順（管理者・教員の上位から順）で保存する
            [
              for (final role in kApprovalRouteRoles)
                if (roles.contains(role.dbValue)) role.dbValue,
            ],
        ],
        actorUserId: widget.actorUserId,
      );
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('承認ルートを保存しました')));
    } on ApplicationPermissionException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final steps = _steps;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.paddingOf(context).bottom + 24,
      ),
      children: [
        Text(
          '承認ルート',
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '申請の種類ごとに、承認の次数と、各次数を承認できるロールを決めます。'
          '保存すると新しい版になり、すでに提出された申請は提出時のルートのまま進みます。'
          '同じ人が複数の次数を続けて承認することはできません。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        DropdownButton<String>(
          key: kApprovalRouteTypeKey,
          value: _typeId,
          isExpanded: true,
          items: [
            for (final type in ApplicationType.all)
              DropdownMenuItem(
                value: type.value,
                child: Text(type.label, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: _saving || steps == null
              ? null
              : (value) {
                  if (value == null || value == _typeId) return;
                  _typeId = value;
                  _load();
                },
        ),
        const SizedBox(height: 8),
        if (steps == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else ...[
          Text(
            '現在の版: $_version（${steps.length}段階）',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < steps.length; i++) _buildStep(theme, i, steps),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: kApprovalRouteAddStepKey,
              onPressed: _saving || steps.length >= kMaxApprovalSteps
                  ? null
                  : () => setState(() => steps.add(<String>{})),
              icon: const Icon(Icons.add),
              label: Text('${steps.length + 1}次承認を追加'),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _error!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          const SizedBox(height: 8),
          FilledButton(
            key: kApprovalRouteSaveKey,
            onPressed: _saving ? null : _save,
            child: const Text('保存'),
          ),
        ],
      ],
    );
  }

  Widget _buildStep(ThemeData theme, int index, List<Set<String>> steps) {
    final step = index + 1;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('$step次承認', style: theme.textTheme.titleMedium),
                ),
                if (steps.length > 1)
                  IconButton(
                    key: approvalRouteRemoveStepKey(step),
                    tooltip: 'この次数を削除',
                    onPressed: _saving
                        ? null
                        : () => setState(() => steps.removeAt(index)),
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final UserRole role in kApprovalRouteRoles)
                  Builder(
                    builder: (context) {
                      final p = MonoPalette.of(context);
                      final isSelected = steps[index].contains(role.dbValue);
                      return FilterChip(
                        key: approvalRouteChipKey(step, role.dbValue),
                        label: Text(role.label),
                        selected: isSelected,
                        backgroundColor: p.soft,
                        selectedColor: p.ink,
                        checkmarkColor: p.onInk,
                        side: BorderSide(color: isSelected ? p.ink : p.line),
                        labelStyle: TextStyle(
                          color: isSelected ? p.onInk : p.ink,
                        ),
                        onSelected: _saving
                            ? null
                            : (selected) =>
                                _toggle(index, role.dbValue, selected),
                      );
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
