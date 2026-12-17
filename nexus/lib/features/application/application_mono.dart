import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';
export '../auth/mono_form_theme.dart' show MonoPalette;
import 'application.dart';

// 各種申請まわりのモノトーン配色（白・黒・グレー階調のみ）
const Color kAppInk = Color(0xFF111111);
const Color kAppGrey = Color(0xFF6B6B6B);
const Color kAppLine = Color(0xFFDADADA);
const Color kAppSoft = Color(0xFFF0F0F0);
const Color kAppBg = Color(0xFFF7F7F7);

IconData appStatusIcon(ApplicationStatus status) => switch (status) {
      ApplicationStatus.pending => Icons.schedule,
      ApplicationStatus.approved => Icons.check,
      ApplicationStatus.issued => Icons.description_outlined,
      ApplicationStatus.received => Icons.done_all,
      ApplicationStatus.rejected => Icons.block,
      ApplicationStatus.draft => Icons.edit_note,
      ApplicationStatus.withdrawn => Icons.undo,
    };

/// 状態バッジ。色ではなく、濃淡・枠線・アイコンの違いで区別する
class ApplicationStatusBadge extends StatelessWidget {
  const ApplicationStatusBadge({super.key, required this.status});

  final ApplicationStatus status;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final (Color background, Color foreground, Color border) = switch (status) {
      ApplicationStatus.pending => (p.soft, p.ink, p.line),
      ApplicationStatus.approved => (p.ink, p.onInk, p.ink),
      ApplicationStatus.issued => p.isDark
          ? (const Color(0xFF333842), p.ink, const Color(0xFF474E5C))
          : (const Color(0xFF444444), Colors.white, const Color(0xFF444444)),
      ApplicationStatus.received => p.isDark
          ? (const Color(0xFF282C34), p.ink, const Color(0xFF3E4450))
          : (const Color(0xFF595959), Colors.white, const Color(0xFF595959)),
      ApplicationStatus.rejected => (p.surface, p.ink, p.ink),
      ApplicationStatus.draft ||
      ApplicationStatus.withdrawn => (p.surface, p.grey, p.line),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(appStatusIcon(status), size: 14, color: foreground),
          const SizedBox(width: 4),
          Text(
            status.label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: foreground,
            ),
          ),
        ],
      ),
    );
  }
}
