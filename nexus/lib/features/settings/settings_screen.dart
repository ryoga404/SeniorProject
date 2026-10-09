import 'package:flutter/material.dart';

import 'app_feature.dart';
import 'feature_settings.dart';

/// 設定画面。ホーム画面に出す機能ボタンを、機能ごとに有効／無効にできる。
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.settings});

  final FeatureSettings settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  '機能',
                  style: theme.textTheme.titleSmall
                      ?.copyWith(color: theme.colorScheme.primary),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'オフにした機能は、ホーム画面のボタンが非表示になります',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
              const SizedBox(height: 8),
              for (final feature in AppFeature.values)
                SwitchListTile(
                  key: ValueKey('feature_switch_${feature.name}'),
                  secondary: Icon(feature.icon),
                  title: Text(feature.label),
                  value: settings.isEnabled(feature),
                  onChanged: (value) => settings.setEnabled(feature, value),
                ),
            ],
          );
        },
      ),
    );
  }
}
