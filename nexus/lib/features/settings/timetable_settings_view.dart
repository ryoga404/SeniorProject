import 'package:flutter/material.dart';

import '../timetable/timetable_period_config.dart';

const Key kTimetablePeriodCountKey = ValueKey('timetable_period_count');
const Key kTimetablePeriodAddKey = ValueKey('timetable_period_add');
const Key kTimetablePeriodRemoveKey = ValueKey('timetable_period_remove');
const Key kTimetablePeriodSaveKey = ValueKey('timetable_period_save');

class TimetableSettingsView extends StatefulWidget {
  const TimetableSettingsView({
    super.key,
    required this.settings,
    this.onBeforeSave,
  });

  final TimetablePeriodSettings settings;
  final Future<bool> Function()? onBeforeSave;

  @override
  State<TimetableSettingsView> createState() => _TimetableSettingsViewState();
}

class _TimetableSettingsViewState extends State<TimetableSettingsView> {
  late TimetablePeriodConfig _draft;
  late TimetablePeriodConfig _savedConfig;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _draft = widget.settings.config;
    _savedConfig = widget.settings.config;
    widget.settings.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    widget.settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (!mounted || _saving || _draft != _savedConfig) return;
    setState(() {
      _draft = widget.settings.config;
      _savedConfig = widget.settings.config;
    });
  }

  Future<void> _pickTime(int index, {required bool start}) async {
    final period = _draft.periods[index];
    final minute = start ? period.startMinute : period.endMinute;
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    );
    if (selected == null || !mounted) return;
    final updated = TimetablePeriod(
      startMinute: start
          ? selected.hour * 60 + selected.minute
          : period.startMinute,
      endMinute: start
          ? period.endMinute
          : selected.hour * 60 + selected.minute,
    );
    setState(() {
      _draft = _draft.copyWithPeriod(index, updated);
      _error = null;
    });
  }

  Future<void> _save() async {
    final problem = _draft.validate();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final beforeSave = widget.onBeforeSave;
    if (beforeSave != null && !await beforeSave()) return;
    if (!mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.settings.save(_draft);
      _savedConfig = _draft;
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('時間割設定を保存しました')));
      }
    } catch (error) {
      if (mounted) setState(() => _error = '保存できませんでした: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _formatMinute(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, '0')}:'
      '${(minute % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.paddingOf(context).bottom + 24,
      ),
      children: [
        Text(
          '1日の時限数と各授業時間を設定します。遅刻・早退届の承認時に、申請時刻が含まれる時限を判定します。',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            const Expanded(child: Text('時限数')),
            IconButton(
              key: kTimetablePeriodRemoveKey,
              tooltip: '時限を減らす',
              onPressed: _saving || _draft.periodCount <= 1
                  ? null
                  : () => setState(
                      () => _draft = _draft.withPeriodCount(
                        _draft.periodCount - 1,
                      ),
                    ),
              icon: const Icon(Icons.remove_circle_outline),
            ),
            Text(
              '${_draft.periodCount}',
              key: kTimetablePeriodCountKey,
              style: theme.textTheme.titleMedium,
            ),
            IconButton(
              key: kTimetablePeriodAddKey,
              tooltip: '時限を増やす',
              onPressed: _saving || _draft.periodCount >= kMaxTimetablePeriods
                  ? null
                  : () => setState(
                      () => _draft = _draft.withPeriodCount(
                        _draft.periodCount + 1,
                      ),
                    ),
              icon: const Icon(Icons.add_circle_outline),
            ),
          ],
        ),
        const Divider(),
        for (var index = 0; index < _draft.periodCount; index++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${index + 1}限'),
            subtitle: Row(
              children: [
                TextButton(
                  onPressed: _saving
                      ? null
                      : () => _pickTime(index, start: true),
                  child: Text(_formatMinute(_draft.periods[index].startMinute)),
                ),
                const Text('〜'),
                TextButton(
                  onPressed: _saving
                      ? null
                      : () => _pickTime(index, start: false),
                  child: Text(_formatMinute(_draft.periods[index].endMinute)),
                ),
              ],
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _error!,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        FilledButton(
          key: kTimetablePeriodSaveKey,
          onPressed: _saving ? null : _save,
          child: Text(_saving ? '保存中…' : '時間割設定を保存'),
        ),
      ],
    );
  }
}
