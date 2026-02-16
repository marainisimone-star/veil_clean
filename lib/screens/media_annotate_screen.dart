import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';

class MediaAnnotateScreen extends StatefulWidget {
  const MediaAnnotateScreen({
    super.key,
    required this.sourcePath,
    required this.fileName,
    this.isDocument = false,
  });

  final String sourcePath;
  final String fileName;
  final bool isDocument;

  @override
  State<MediaAnnotateScreen> createState() => _MediaAnnotateScreenState();
}

class _MediaAnnotateScreenState extends State<MediaAnnotateScreen> {
  final GlobalKey _captureKey = GlobalKey();
  final List<_Stroke> _strokes = <_Stroke>[];
  List<Offset> _activePoints = <Offset>[];
  Color _activeColor = Colors.red;
  bool _saving = false;

  bool get _hasImageBackground => _looksLikeImage(widget.sourcePath);

  @override
  Widget build(BuildContext context) {
    final fg = Colors.white;
    final border = Colors.white.withAlpha((0.18 * 255).round());

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        foregroundColor: fg,
        title: const Text('Annotate'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child:
                Text(_saving ? 'Saving…' : 'Save', style: TextStyle(color: fg)),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF161616),
                border: Border(bottom: BorderSide(color: border)),
              ),
              child: Row(
                children: [
                  const Text('Pen:', style: TextStyle(color: Colors.white70)),
                  const SizedBox(width: 8),
                  _colorPill(Colors.red),
                  const SizedBox(width: 8),
                  _colorPill(Colors.black),
                  const SizedBox(width: 8),
                  _colorPill(Colors.white),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: _strokes.isEmpty
                        ? null
                        : () => setState(_strokes.clear),
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: const Text('Clear'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: RepaintBoundary(
                    key: _captureKey,
                    child: GestureDetector(
                      onPanStart: (d) =>
                          setState(() => _activePoints = [d.localPosition]),
                      onPanUpdate: (d) => setState(() =>
                          _activePoints = [..._activePoints, d.localPosition]),
                      onPanEnd: (_) {
                        if (_activePoints.length < 2) {
                          setState(() => _activePoints = <Offset>[]);
                          return;
                        }
                        setState(() {
                          _strokes.add(_Stroke(
                              points: List<Offset>.from(_activePoints),
                              color: _activeColor));
                          _activePoints = <Offset>[];
                        });
                      },
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _background(),
                          CustomPaint(
                            painter: _StrokePainter(
                              strokes: [
                                ..._strokes,
                                if (_activePoints.length > 1)
                                  _Stroke(
                                      points: _activePoints,
                                      color: _activeColor),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _background() {
    if (_hasImageBackground) {
      return Container(
        color: Colors.black,
        child: Center(
          child: Image.file(
            File(widget.sourcePath),
            fit: BoxFit.cover,
            alignment: Alignment.center,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, __, ___) => _docPlaceholder(),
          ),
        ),
      );
    }
    return _docPlaceholder();
  }

  Widget _docPlaceholder() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF262626), Color(0xFF101010)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.insert_drive_file_outlined,
                color: Colors.white70, size: 56),
            const SizedBox(height: 12),
            Text(
              widget.fileName,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              widget.isDocument
                  ? 'Draw notes over this document card (red / black / white).'
                  : 'Draw over media.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _colorPill(Color color) {
    final selected = _activeColor.toARGB32() == color.toARGB32();
    return InkWell(
      onTap: () => setState(() => _activeColor = color),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected
                ? Colors.amber
                : Colors.white.withAlpha((0.45 * 255).round()),
            width: selected ? 2 : 1,
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final boundary = _captureKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) {
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Could not save annotation.')),
        );
        return;
      }
      final ui.Image image = await boundary.toImage(pixelRatio: 2.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) {
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Could not export annotation image.')),
        );
        return;
      }
      final base = await getApplicationDocumentsDirectory();
      final mediaDir =
          Directory('${base.path}${Platform.pathSeparator}vetrina_media');
      if (!await mediaDir.exists()) {
        await mediaDir.create(recursive: true);
      }
      final outPath =
          '${mediaDir.path}${Platform.pathSeparator}${DateTime.now().millisecondsSinceEpoch}_annotated.png';
      final out = File(outPath);
      await out.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
      if (!mounted) return;
      Navigator.pop(context, out.path);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Could not save annotation.')),
      );
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  bool _looksLikeImage(String path) {
    final p = path.toLowerCase();
    return p.endsWith('.png') ||
        p.endsWith('.jpg') ||
        p.endsWith('.jpeg') ||
        p.endsWith('.webp') ||
        p.endsWith('.gif') ||
        p.endsWith('.bmp');
  }
}

class _Stroke {
  const _Stroke({
    required this.points,
    required this.color,
  });

  final List<Offset> points;
  final Color color;
}

class _StrokePainter extends CustomPainter {
  const _StrokePainter({required this.strokes});

  final List<_Stroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      if (stroke.points.length < 2) continue;
      final paint = Paint()
        ..color = stroke.color
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path()
        ..moveTo(stroke.points.first.dx, stroke.points.first.dy);
      for (var i = 1; i < stroke.points.length; i++) {
        final p = stroke.points[i];
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StrokePainter oldDelegate) {
    return oldDelegate.strokes != strokes;
  }
}
