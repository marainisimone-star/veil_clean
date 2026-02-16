import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'vetrina_video_preview.dart';

class VetrinaVideoTeaser extends StatefulWidget {
  const VetrinaVideoTeaser({
    super.key,
    this.url,
    this.localPath,
    this.height = 220,
    this.borderRadius = const BorderRadius.vertical(top: Radius.circular(18)),
    this.onTap,
    this.teaserDuration = const Duration(seconds: 3),
  });

  final String? url;
  final String? localPath;
  final double height;
  final BorderRadius borderRadius;
  final VoidCallback? onTap;
  final Duration teaserDuration;

  @override
  State<VetrinaVideoTeaser> createState() => _VetrinaVideoTeaserState();
}

class _VetrinaVideoTeaserState extends State<VetrinaVideoTeaser> {
  VideoPlayerController? _controller;
  bool _ready = false;
  bool _error = false;
  bool _loopingNow = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final url = widget.url?.trim() ?? '';
      final local = _resolvePath(widget.localPath ?? '');
      final fileUrlPath = _resolveFileUrlPath(url);
      VideoPlayerController? controller;
      if (fileUrlPath.isNotEmpty) {
        final f = File(fileUrlPath);
        if (await f.exists()) {
          controller = VideoPlayerController.file(f);
        }
      } else if (url.isNotEmpty) {
        controller = VideoPlayerController.networkUrl(Uri.parse(url));
      } else if (local.isNotEmpty) {
        final f = File(local);
        if (await f.exists()) {
          controller = VideoPlayerController.file(f);
        }
      }
      if (controller == null) {
        setState(() => _error = true);
        return;
      }

      await controller.initialize();
      await controller.setVolume(0);
      controller.addListener(_tickLoop);
      await controller.play();

      if (!mounted) return;
      setState(() {
        _controller = controller;
        _ready = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = true);
    }
  }

  Future<void> _tickLoop() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized || _loopingNow) return;
    final pos = c.value.position;
    if (pos >= widget.teaserDuration) {
      _loopingNow = true;
      try {
        await c.pause();
        await c.seekTo(Duration.zero);
        await c.play();
      } catch (_) {}
      _loopingNow = false;
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_tickLoop);
    _controller?.dispose();
    super.dispose();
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
    final content = _ready && _controller != null && !_error
        ? Stack(
            fit: StackFit.expand,
            children: [
              FittedBox(
                fit: BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: _controller!.value.size.width,
                  height: _controller!.value.size.height,
                  child: VideoPlayer(_controller!),
                ),
              ),
              Container(color: Colors.black.withAlpha((0.18 * 255).round())),
              Center(
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: Colors.black.withAlpha((0.36 * 255).round()),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white.withAlpha((0.70 * 255).round())),
                  ),
                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 32),
                ),
              ),
            ],
          )
        : _error
            ? VetrinaVideoPreview(
                url: widget.url,
                localPath: widget.localPath,
                height: widget.height,
                borderRadius: widget.borderRadius,
                onTap: widget.onTap,
              )
            : Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF2C2C2C), Color(0xFF101010)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Center(
              child: Icon(
                _error ? Icons.videocam_off_outlined : Icons.play_circle_outline,
                color: Colors.white70,
                size: 46,
              ),
            ),
          );

    if (_error) return content;

    final clipped = ClipRRect(
      borderRadius: widget.borderRadius,
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: content,
      ),
    );
    if (widget.onTap == null) return clipped;
    return InkWell(onTap: widget.onTap, child: clipped);
  }
}
