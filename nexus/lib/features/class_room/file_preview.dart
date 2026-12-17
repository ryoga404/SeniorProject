import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../auth/mono_form_theme.dart';
import '../shell/mono_list_widgets.dart';

/// ファイルをその場で開いて見せるときの種類
enum FilePreviewKind { image, pdf, text, unsupported }

/// テキストとして開く拡張子
const Set<String> kTextPreviewExtensions = {
  'txt',
  'md',
  'csv',
  'tsv',
  'json',
  'xml',
  'log',
  'html',
  'css',
  'js',
  'dart',
  'py',
  'java',
  'c',
  'cpp',
  'h',
  'yaml',
  'yml',
  'sql',
};

const Set<String> kImagePreviewExtensions = {
  'png',
  'jpg',
  'jpeg',
  'gif',
  'webp',
  'bmp',
};

/// テキストの先頭だけを見せる上限（これを超える分は切る）
const int kMaxTextPreviewBytes = 512 * 1024;

/// ファイル名の拡張子から、その場で開ける種類を決める
FilePreviewKind previewKindOf(String name) {
  final dot = name.lastIndexOf('.');
  final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  if (kImagePreviewExtensions.contains(ext)) return FilePreviewKind.image;
  if (ext == 'pdf') return FilePreviewKind.pdf;
  if (kTextPreviewExtensions.contains(ext)) return FilePreviewKind.text;
  return FilePreviewKind.unsupported;
}

/// ファイルの中身をその場で表示する部品（画像・PDF・テキスト）。
/// 開けない種類のときは、その旨と [onDownload]（あれば）のボタンを出す
class FilePreview extends StatelessWidget {
  const FilePreview({
    super.key,
    required this.name,
    required this.bytes,
    this.onDownload,
  });

  final String name;
  final Uint8List bytes;
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context) {
    switch (previewKindOf(name)) {
      case FilePreviewKind.image:
        return InteractiveViewer(
          maxScale: 5.0,
          child: Center(
            child: Image.memory(
              bytes,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => _message(context, '画像を表示できません'),
            ),
          ),
        );
      case FilePreviewKind.pdf:
        return PdfPreview(
          build: (_) async => bytes,
          padding: const EdgeInsets.all(8),
          useActions: false,
          canChangeOrientation: false,
          canChangePageFormat: false,
          canDebug: false,
          allowPrinting: false,
          allowSharing: false,
          pdfFileName: name,
        );
      case FilePreviewKind.text:
        final clipped = bytes.length > kMaxTextPreviewBytes;
        final text = utf8.decode(
          clipped ? bytes.sublist(0, kMaxTextPreviewBytes) : bytes,
          allowMalformed: true,
        );
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(
                clipped ? '$text\n…（以降は省略しました）' : text,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  height: 1.5,
                  color: MonoPalette.of(context).ink,
                ),
              ),
            ),
          ),
        );
      case FilePreviewKind.unsupported:
        return _message(
          context,
          'この種類のファイルはここでは開けません',
          action: onDownload == null
              ? null
              : FilledButton.icon(
                  style: kMonoCompactFilled,
                  onPressed: onDownload,
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: const Text('ダウンロード'),
                ),
        );
    }
  }

  Widget _message(BuildContext context, String text, {Widget? action}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: MonoPalette.of(context).grey),
            ),
            if (action != null) ...[const SizedBox(height: 12), action],
          ],
        ),
      ),
    );
  }
}
