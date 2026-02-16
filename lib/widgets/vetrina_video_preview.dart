import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:video_thumbnail/video_thumbnail.dart';

class VetrinaVideoPreview extends StatefulWidget {
  const VetrinaVideoPreview({
    super.key,
    this.url,
    this.localPath,
    this.height = 220,
    this.borderRadius = const BorderRadius.vertical(top: Radius.circular(18)),
    this.onTap,
  });

  final String? url;
  final String? localPath;
  final double height;
  final BorderRadius borderRadius;
  final VoidCallback? onTap;

  @override
  State<VetrinaVideoPreview> createState() => _VetrinaVideoPreviewState();
}

class _VetrinaVideoPreviewState extends State<VetrinaVideoPreview> {
  late Future<Uint8List?> _thumbFuture;

  @override
  void initState() {
    super.initState();
    _thumbFuture = _loadThumb();
  }

  @override
  void didUpdateWidget(covariant VetrinaVideoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.localPath != widget.localPath) {
      _thumbFuture = _loadThumb();
    }
  }

  Future<Uint8List?> _loadThumb() async {
    final url = widget.url?.trim() ?? '';
    final localPath = _resolvePath(widget.localPath ?? '');
    final fileUrlPath = _resolveFileUrlPath(url);
    final effectiveUrl = fileUrlPath.isNotEmpty ? '' : url;
    final effectiveLocalPath = localPath.isNotEmpty ? localPath : fileUrlPath;
    if (effectiveUrl.isEmpty && effectiveLocalPath.isEmpty) return null;

    final localExists =
        effectiveLocalPath.isNotEmpty && File(effectiveLocalPath).existsSync();
    final candidates = <String>[
      if (localExists) effectiveLocalPath,
      if (effectiveUrl.isNotEmpty) effectiveUrl,
      if (!localExists && effectiveLocalPath.isNotEmpty) effectiveLocalPath,
    ];

    for (final source in candidates) {
      try {
        final data = await VideoThumbnail.thumbnailData(
          video: source,
          imageFormat: ImageFormat.JPEG,
          quality: 70,
          maxWidth: 1280,
          timeMs: 900,
        );
        if (data != null && data.isNotEmpty) return data;
      } catch (_) {}
    }
    return null;
  }

  String _resolvePath(String path) {
    final p = path.trim();
    if (p.isEmpty) return '';
    if (p.startsWith('file://')) {
      try {
        return Uri.parse(p).toFilePath();
      } catch (_) {
        return '';
      }
    }
    return p;
  }

  String _resolveFileUrlPath(String value) {
    final v = value.trim();
    if (!v.startsWith('file://')) return '';
    try {
      return Uri.parse(v).toFilePath();
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = FutureBuilder<Uint8List?>(
      future: _thumbFuture,
      builder: (context, snap) {
        final data = snap.data;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (data != null)
              Image.memory(data, fit: BoxFit.cover)
            else
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFF2C2C2C), Color(0xFF101010)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
              ),
            Container(color: Colors.black.withAlpha((0.25 * 255).round())),
            Center(
              child: Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: Colors.black.withAlpha((0.45 * 255).round()),
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: Colors.white.withAlpha((0.7 * 255).round())),
                ),
                child: const Icon(Icons.play_arrow_rounded,
                    color: Colors.white, size: 34),
              ),
            ),
          ],
        );
      },
    );

    final clipped = ClipRRect(
      borderRadius: widget.borderRadius,
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: content,
      ),
    );

    if (widget.onTap == null) return clipped;
    return InkWell(
      onTap: widget.onTap,
      child: clipped,
    );
  }
}
