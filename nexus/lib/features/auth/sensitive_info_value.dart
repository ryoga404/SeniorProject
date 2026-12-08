import 'package:flutter/material.dart';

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
    final size = widget.compact ? 32.0 : 40.0;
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
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints(minWidth: size, minHeight: size),
          iconSize: widget.compact ? 18 : 20,
          icon: Icon(
            _visible
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
          ),
        ),
      ],
    );
  }
}
