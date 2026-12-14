import 'package:flutter/material.dart';

import 'chat_center.dart';

/// チャット内のユーザーアイコンに、オンライン中だけ緑の点を重ねる。
class ChatOnlineAvatar extends StatelessWidget {
  const ChatOnlineAvatar({
    super.key,
    required this.chat,
    required this.userId,
    required this.child,
  });

  final ChatCenter chat;
  final String userId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: chat,
      builder: (context, _) {
        return Stack(
          clipBehavior: Clip.none,
          children: [
            child,
            if (chat.isOnline(userId))
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: const Color(0xFF2EAD59),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.surface,
                      width: 2,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
