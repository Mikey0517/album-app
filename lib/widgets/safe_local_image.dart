import 'dart:io';

import 'package:flutter/material.dart';

import '../core/design/colors.dart';
import '../core/local_image_preview.dart';

/// 显示本地图片（可能是 HEIC/HEIF）：先经 [LocalImagePreview] 转成 JPEG 再交给
/// `Image.file`，避免 Flutter 引擎解码 HEIF 时 JNI 断言 abort 整个进程。
///
/// 只对「格式不安全」的文件做转换；JPEG/PNG 仍然直接读原文件。
class SafeLocalImage extends StatefulWidget {
  final String path;
  final BoxFit fit;
  final int? cacheWidth;
  final Widget? placeholder;

  const SafeLocalImage({
    super.key,
    required this.path,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.placeholder,
  });

  @override
  State<SafeLocalImage> createState() => _SafeLocalImageState();
}

class _SafeLocalImageState extends State<SafeLocalImage> {
  String? _resolved;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SafeLocalImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _resolved = null;
      _failed = false;
      _load();
    }
  }

  Future<void> _load() async {
    final path = await LocalImagePreview.resolveIfNeeded(widget.path);
    if (!mounted) return;
    setState(() {
      _resolved = path;
      _failed = path == null;
    });
  }

  Widget _placeholder() =>
      widget.placeholder ??
      Center(
        child: Icon(Icons.image_outlined, color: AppColors.textTertiary),
      );

  @override
  Widget build(BuildContext context) {
    final path = _resolved;
    if (_failed) return _placeholder();
    if (path == null) return _placeholder();
    return Image.file(
      File(path),
      fit: widget.fit,
      cacheWidth: widget.cacheWidth,
      errorBuilder: (context, error, stackTrace) => _placeholder(),
    );
  }
}
