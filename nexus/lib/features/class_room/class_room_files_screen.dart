import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
import '../school_class/school_class.dart';
import '../shell/mono_list_widgets.dart';
import 'class_room.dart';
import 'class_room_repository.dart';
import 'file_preview.dart';
import 'local_file_service.dart';

/// 一覧の右にプレビューを並べられる最小の幅。これより狭いときは、押すと全画面で開く
const double kFilesSplitMinWidth = 720;

/// アップロードボタンをテストで探すためのキー
const Key kUploadButtonKey = ValueKey('class_room_upload_button');

/// クラスルームのファイル画面。さまざまな種類のファイルをアップロードして共有できる。
///
/// - アップロード: 端末のファイル選択ダイアログから複数まとめて選べる（1件 50MB まで）
/// - ダウンロード: 一覧のファイルを端末に保存する
/// - 削除: 確認のうえ削除する
///
/// アップロードした人は、ログイン中のユーザー名（ログインしていないときは [kSystemUserName]）。
class ClassRoomFilesScreen extends StatefulWidget {
  const ClassRoomFilesScreen({
    super.key,
    required this.schoolClass,
    required this.repository,
    required this.fileService,
    this.actorId,
    this.actorRole,
    this.authorName = kSystemUserName,
  });

  final SchoolClass schoolClass;
  final ClassRoomRepository repository;
  final LocalFileService fileService;
  final String? actorId;
  final UserRole? actorRole;

  /// アップロードする人の名前（ログイン中のユーザー名。ログインしていないときは [kSystemUserName]）
  final String authorName;

  @override
  State<ClassRoomFilesScreen> createState() => _ClassRoomFilesScreenState();
}

class _ClassRoomFilesScreenState extends State<ClassRoomFilesScreen> {
  List<ClassFile> _files = const [];
  bool _loading = true;
  String? _loadError;

  /// アップロード・ダウンロード中（二重操作を防ぐ）
  bool _busy = false;
  final _search = TextEditingController();
  ClassFileSort _sort = ClassFileSort.newest;

  /// 右のビューで開いているファイルと、その中身（読み込み中は null）
  ClassFile? _selected;
  Future<Uint8List>? _selectedBytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final files = await widget.repository.files(
        widget.schoolClass.id,
        query: _search.text,
        sort: _sort,
      );
      if (!mounted) return;
      setState(() {
        _files = files;
        _loading = false;
        _loadError = null;
      });
    } on ClassRoomException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e.message;
      });
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _upload() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final picked = await widget.fileService.pickFiles();
      var uploaded = 0;
      final errors = <String>[];

      for (final file in picked) {
        try {
          // 大きいファイルは、読み込む前にサイズで弾く
          validateFileInput(
            name: file.name,
            uploader: widget.authorName,
            size: file.size,
          );
          final bytes = await file.readBytes();
          await widget.repository.addFile(
            classId: widget.schoolClass.id,
            name: file.name,
            bytes: bytes,
            uploader: widget.authorName,
            uploaderId: widget.actorId,
            uploaderRole: widget.actorRole,
          );
          uploaded++;
        } on ClassRoomException catch (e) {
          errors.add(e.message);
        } catch (_) {
          errors.add('ファイル「${file.name}」を読み込めませんでした');
        }
      }

      if (!mounted) return;
      if (picked.isNotEmpty) await _load();
      if (!mounted) return;
      if (errors.isNotEmpty) {
        final head = uploaded > 0 ? '$uploaded件をアップロードしました。\n' : '';
        _showMessage('$head${errors.join('\n')}');
      } else if (uploaded > 0) {
        _showMessage('$uploaded件をアップロードしました');
      }
    } catch (_) {
      if (mounted) _showMessage('ファイルを選べませんでした');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download(
    ClassFile file, {
    BuildContext? messengerContext,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    void notify(String message) {
      final ctx = (messengerContext != null && messengerContext.mounted)
          ? messengerContext
          : (mounted ? context : null);
      if (ctx == null) return;
      ScaffoldMessenger.of(ctx)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }

    try {
      final bytes = await widget.repository.readFile(file.id);
      final saved = await widget.fileService.saveFile(file.name, bytes);
      if (saved) notify('「${file.name}」を保存しました');
    } on ClassRoomException catch (e) {
      notify(e.message);
      if (mounted) await _load();
    } catch (_) {
      notify('「${file.name}」を保存できませんでした');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// ファイルをその場で開く。広い画面では一覧の右のビュー、狭い画面では全画面で開く
  void _open(ClassFile file, {required bool split}) {
    final bytes = widget.repository.readFile(file.id);
    if (split) {
      setState(() {
        _selected = file;
        _selectedBytes = bytes;
      });
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeContext) => Theme(
          data: monoScreenTheme(Theme.of(routeContext)),
          child: Builder(
            builder: (scaffoldContext) => Scaffold(
              appBar: AppBar(
                title: Text(file.name),
                actions: [
                  IconButton(
                    tooltip: 'ダウンロード',
                    icon: const Icon(Icons.download_outlined),
                    onPressed: () =>
                        _download(file, messengerContext: scaffoldContext),
                  ),
                ],
              ),
              body: _previewBody(
                file,
                bytes,
                messengerContext: scaffoldContext,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 中身を読み込んでから [FilePreview] を出す
  Widget _previewBody(
    ClassFile file,
    Future<Uint8List> bytes, {
    BuildContext? messengerContext,
  }) {
    return FutureBuilder<Uint8List>(
      key: ValueKey('class_file_preview_${file.id}'),
      future: bytes,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return const MonoMessage('ファイルを開けませんでした');
        }
        return FilePreview(
          name: file.name,
          bytes: snapshot.data!,
          onDownload: () =>
              _download(file, messengerContext: messengerContext),
        );
      },
    );
  }

  /// 右のビュー（ファイル未選択のときは案内）
  Widget _buildPreviewPane() {
    final file = _selected;
    if (file == null) {
      return const MonoMessage('ファイルを選ぶと、ここで開きます');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  file.name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: MonoPalette.of(context).ink,
                  ),
                ),
              ),
              IconButton(
                tooltip: '閉じる',
                icon: Icon(Icons.close, color: MonoPalette.of(context).grey),
                onPressed: () => setState(() {
                  _selected = null;
                  _selectedBytes = null;
                }),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: _previewBody(file, _selectedBytes!)),
      ],
    );
  }

  Future<void> _delete(ClassFile file) async {
    final ok = await showMonoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('ファイルを削除'),
        content: Text('「${file.name}」を削除しますか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.repository.deleteFile(
        file.id,
        actorId: widget.actorId,
        actorRole: widget.actorRole,
      );
    } on ClassRoomException catch (e) {
      if (mounted) _showMessage(e.message);
    }
    if (_selected?.id == file.id) {
      _selected = null;
      _selectedBytes = null;
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: monoScreenTheme(Theme.of(context)),
      child: Scaffold(
        appBar: AppBar(
          title: Text('ファイル ・ ${widget.schoolClass.name}'),
          bottom: _busy
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    backgroundColor: MonoPalette.of(context).line,
                  ),
                )
              : null,
        ),
        body: SafeArea(
          top: false,
          child: Padding(
            padding: isCompactViewport(context)
                ? const EdgeInsets.fromLTRB(8, 8, 8, 8)
                : const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: MonoPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildToolbar(),
                const Divider(height: 1),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final split = constraints.maxWidth >= kFilesSplitMinWidth;
                      if (!split) return _buildBody(split: false);
                      // 左に一覧、右にその場で開いたファイル
                      return Row(
                        children: [
                          SizedBox(
                            width: (constraints.maxWidth * 0.4)
                                .clamp(320.0, 480.0)
                                .toDouble(),
                            child: _buildBody(split: true),
                          ),
                          const VerticalDivider(width: 1),
                          Expanded(child: _buildPreviewPane()),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        ),
      ),
    );
  }

  Widget _buildToolbar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 200, maxWidth: 360),
            child: TextField(
              controller: _search,
              decoration: const InputDecoration(
                hintText: 'ファイル名で検索',
                prefixIcon: Icon(Icons.search, size: 20),
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
              onChanged: (_) => _load(),
            ),
          ),
          SizedBox(
            width: 132,
            child: Builder(
              builder: (context) {
                final p = MonoPalette.of(context);
                return DropdownButtonFormField<ClassFileSort>(
                  initialValue: _sort,
                  isExpanded: true,
                  dropdownColor: p.isDark ? p.elevated : p.surface,
                  borderRadius: BorderRadius.circular(10),
                  focusColor: Colors.transparent,
                  icon: Icon(Icons.expand_more, color: p.grey),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                    color: p.ink,
                  ),
              decoration: const InputDecoration(
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
              onChanged: _busy
                  ? null
                  : (value) {
                      if (value == null) return;
                      setState(() => _sort = value);
                      _load();
                    },
              items: const [
                DropdownMenuItem(
                  value: ClassFileSort.newest,
                  child: Text('新しい順'),
                ),
                DropdownMenuItem(
                  value: ClassFileSort.oldest,
                  child: Text('古い順'),
                ),
                DropdownMenuItem(
                  value: ClassFileSort.nameAscending,
                  child: Text('名前順'),
                ),
                DropdownMenuItem(
                  value: ClassFileSort.sizeDescending,
                  child: Text('サイズ順'),
                ),
              ],
            );
              },
            ),
          ),
          FilledButton.icon(
            key: kUploadButtonKey,
            style: kMonoCompactFilled,
            onPressed: _busy ? null : _upload,
            icon: const Icon(Icons.upload_file_outlined, size: 18),
            label: const Text('アップロード'),
          ),
        ],
      ),
    );
  }

  Widget _buildBody({required bool split}) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _loadError;
    if (error != null) {
      return MonoMessage(error);
    }
    if (_files.isEmpty) {
      return const MonoMessage('まだファイルがありません\n「アップロード」から追加できます');
    }

    return ListView.separated(
      itemCount: _files.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final p = MonoPalette.of(context);
        final file = _files[index];
        return ListTile(
          selected: split && _selected?.id == file.id,
          selectedTileColor: p.soft,
          selectedColor: p.ink,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          leading: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: p.soft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(_iconFor(file.name), size: 20, color: p.ink),
          ),
          title: Text(
            file.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: p.ink,
            ),
          ),
          subtitle: Text(
            '${formatFileSize(file.size)} ・ ${file.uploader} ・ '
            '${formatClassRoomDateTime(file.uploadedAt)}',
            style: TextStyle(fontSize: 12, color: p.grey),
          ),
          onTap: _busy ? null : () => _open(file, split: split),
          trailing: () {
            final canDelete = canManageClassRoomContent(
              ownerId: file.uploaderId,
              ownerRole: file.uploaderRole,
              actorId: widget.actorId ?? widget.authorName,
              actorRole: widget.actorRole ?? UserRole.admin,
            );
            if (isCompactViewport(context) && canDelete) {
              return PopupMenuButton<String>(
                tooltip: '操作',
                enabled: !_busy,
                icon: Icon(Icons.more_vert, color: p.grey),
                onSelected: (value) {
                  if (value == 'download') _download(file);
                  if (value == 'delete') _delete(file);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'download',
                    child: Row(
                      children: [
                        Icon(Icons.download_outlined, size: 18),
                        SizedBox(width: 8),
                        Text('ダウンロード'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(Icons.delete_outline, size: 18),
                        SizedBox(width: 8),
                        Text('削除'),
                      ],
                    ),
                  ),
                ],
              );
            }
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'ダウンロード',
                  icon: Icon(Icons.download_outlined, color: p.grey),
                  onPressed: _busy ? null : () => _download(file),
                ),
                if (canDelete)
                  IconButton(
                    tooltip: '削除',
                    icon: Icon(Icons.delete_outline, color: p.grey),
                    onPressed: _busy ? null : () => _delete(file),
                  ),
              ],
            );
          }(),
        );
      },
    );
  }

  /// 拡張子からファイルの種類に合うアイコンを選ぶ
  static IconData _iconFor(String name) {
    final dot = name.lastIndexOf('.');
    final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    switch (ext) {
      case 'pdf':
        return Icons.picture_as_pdf_outlined;
      case 'png':
      case 'jpg':
      case 'jpeg':
      case 'gif':
      case 'webp':
      case 'bmp':
        return Icons.image_outlined;
      case 'mp4':
      case 'mov':
      case 'avi':
      case 'mkv':
      case 'webm':
        return Icons.movie_outlined;
      case 'mp3':
      case 'wav':
      case 'm4a':
      case 'flac':
        return Icons.audiotrack_outlined;
      case 'zip':
      case '7z':
      case 'rar':
      case 'tar':
      case 'gz':
        return Icons.folder_zip_outlined;
      case 'xls':
      case 'xlsx':
      case 'csv':
        return Icons.table_chart_outlined;
      case 'ppt':
      case 'pptx':
        return Icons.slideshow_outlined;
      case 'doc':
      case 'docx':
      case 'txt':
      case 'md':
        return Icons.description_outlined;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }
}
