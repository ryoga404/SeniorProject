import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class SensitiveInfoValue extends StatefulWidget {
  const SensitiveInfoValue({
    super.key,
    required this.value,
    required this.label,
    this.style,
    this.compact = false,
    this.maxLines,
  });

  final String value;
  final String label;
  final TextStyle? style;
  final bool compact;
  final int? maxLines;

  @override
  State<SensitiveInfoValue> createState() => _SensitiveInfoValueState();
}

class _SensitiveInfoValueState extends State<SensitiveInfoValue> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) {
    const double size = 44.0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            _visible ? widget.value : '*******',
            style: widget.style,
            maxLines: widget.maxLines,
            overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
          ),
        ),
        IconButton(
          tooltip: '${widget.label}を${_visible ? '非表示' : '表示'}',
          onPressed: () => setState(() => _visible = !_visible),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: size, minHeight: size),
          iconSize: widget.compact ? 18 : 20,
          icon: Icon(
            _visible
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
          ),
        ),
        IconButton(
          tooltip: _visible ? '${widget.label}をコピー' : '表示するとコピーできます',
          onPressed: _visible ? _copyValue : null,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: size, minHeight: size),
          iconSize: widget.compact ? 18 : 20,
          icon: const Icon(Icons.copy_outlined),
        ),
      ],
    );
  }

  Future<void> _copyValue() async {
    await Clipboard.setData(ClipboardData(text: widget.value));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('${widget.label}をコピーしました')));
  }
}
