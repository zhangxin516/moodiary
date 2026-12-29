import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_store.dart';
import 'package:mui/mui.dart';
import 'package:path/path.dart' as p;

/// Secondary crop for a card skin.
///
/// The window is locked to the card's own ratio; the picture moves and zooms
/// behind it, so whatever ends up inside the frame is exactly what the card
/// will show — no stretching, no guessing.
///
/// Performance notes, because the first version crawled:
/// * the preview is decoded down to ~1600 px on the long edge. A 12 MP phone
///   photo was being textured and resampled every frame, which is what made the
///   drag stutter; the full-resolution file is only decoded once, on save.
/// * the drag/pinch state lives in a [ValueNotifier] and only the image layer
///   listens, so moving a finger repaints one layer instead of rebuilding the
///   page.
/// * the picture is moved with a paint-only [Transform] over a fixed-size child;
///   resizing a SizedBox every frame forced a layout pass per pointer event.
class CardCropPage extends StatefulWidget {
  const CardCropPage({
    super.key,
    required this.sourcePath,
    required this.aspectRatio,
  });

  final String sourcePath;
  final double aspectRatio;

  @override
  State<CardCropPage> createState() => _CardCropPageState();
}

/// Zoom + translation of the picture, in window pixels.
class _CropView {
  const _CropView(this.zoom, this.offset);

  final double zoom;
  final Offset offset;
}

class _CardCropPageState extends State<CardCropPage> {
  /// Longest edge the interactive preview is decoded at.
  static const int _previewEdge = 1600;

  ui.Image? _preview;
  Uint8List? _bytes;
  String? _error;
  bool _saving = false;

  final _view = ValueNotifier<_CropView>(const _CropView(1, Offset.zero));

  double _gestureStartZoom = 1;
  Size _window = Size.zero;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _view.dispose();
    _preview?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final bytes = await File(widget.sourcePath).readAsBytes();
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: _previewEdge,
      );
      final frame = await codec.getNextFrame();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _bytes = bytes;
        _preview = frame.image;
      });
      _view.value = _clampOffset(_view.value);
    } on Object catch (exception) {
      if (!mounted) return;
      setState(() => _error = '$exception');
    }
  }

  double get _baseScale {
    final image = _preview;
    if (image == null || _window.isEmpty) return 1;
    return math.max(_window.width / image.width, _window.height / image.height);
  }

  /// Keeps the picture covering the window at the given zoom.
  _CropView _clampOffset(_CropView view) {
    final image = _preview;
    if (image == null || _window.isEmpty) return view;
    final scale = _baseScale * view.zoom;
    final maxDx = _window.width - image.width * scale;
    final maxDy = _window.height - image.height * scale;
    return _CropView(
      view.zoom,
      Offset(
        view.offset.dx.clamp(math.min(maxDx, 0), 0),
        view.offset.dy.clamp(math.min(maxDy, 0), 0),
      ),
    );
  }

  void _reset() => _view.value = const _CropView(1, Offset.zero);

  Future<void> _confirm() async {
    final bytes = _bytes;
    final preview = _preview;
    if (bytes == null || preview == null || _saving) return;
    setState(() => _saving = true);
    ui.Image? full;
    try {
      final view = _view.value;
      final scale = _baseScale * view.zoom;
      // The same crop expressed as fractions of the picture, so it can be
      // replayed against the full-resolution decode.
      final left = (-view.offset.dx / scale) / preview.width;
      final top = (-view.offset.dy / scale) / preview.height;
      final width = (_window.width / scale) / preview.width;
      final height = (_window.height / scale) / preview.height;

      final codec = await ui.instantiateImageCodec(bytes);
      full = (await codec.getNextFrame()).image;
      final source = Rect.fromLTWH(
        left * full.width,
        top * full.height,
        width * full.width,
        height * full.height,
      );
      // Big enough to look sharp on a phone, never upscaled past the pixels we
      // actually have.
      final outWidth = source.width.clamp(320.0, 1800.0);
      final outHeight = outWidth / widget.aspectRatio;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        full,
        source,
        Rect.fromLTWH(0, 0, outWidth, outHeight),
        Paint()..filterQuality = FilterQuality.high,
      );
      final picture = recorder.endRecording();
      final output = await picture.toImage(outWidth.round(), outHeight.round());
      final data = await output.toByteData(format: ui.ImageByteFormat.png);
      output.dispose();
      if (data == null) throw StateError('encode failed');

      final dir = CardPackStore.instance.photoDir;
      final path = p.join(
        dir,
        '${DateTime.now().microsecondsSinceEpoch}-skin.png',
      );
      await File(path).writeAsBytes(data.buffer.asUint8List());
      if (!mounted) return;
      Navigator.of(context).pop(path);
    } on Object catch (exception) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '$exception';
      });
    } finally {
      full?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    final preview = _preview;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(l10n.cardCropTitle),
        actions: [
          TextButton(
            onPressed: preview == null || _saving ? null : _confirm,
            child: _saving
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(l10n.cardCropDone),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: AspectRatio(
                  aspectRatio: widget.aspectRatio,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final size = Size(
                        constraints.maxWidth,
                        constraints.maxHeight,
                      );
                      if (_window != size) {
                        _window = size;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) {
                            _view.value = _clampOffset(_view.value);
                          }
                        });
                      }
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onScaleStart: (_) =>
                            _gestureStartZoom = _view.value.zoom,
                        onScaleUpdate: (details) {
                          final zoom = (_gestureStartZoom * details.scale)
                              .clamp(1.0, 6.0);
                          // focalPointDelta is per frame, so accumulate it.
                          _view.value = _clampOffset(
                            _CropView(
                              zoom,
                              _view.value.offset + details.focalPointDelta,
                            ),
                          );
                        },
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (preview != null)
                                RepaintBoundary(
                                  child: ValueListenableBuilder<_CropView>(
                                    valueListenable: _view,
                                    builder: (context, view, child) {
                                      final scale = _baseScale * view.zoom;
                                      return Transform(
                                        alignment: Alignment.topLeft,
                                        transform: Matrix4.identity()
                                          ..translateByDouble(
                                            view.offset.dx,
                                            view.offset.dy,
                                            0,
                                            1,
                                          )
                                          ..scaleByDouble(scale, scale, 1, 1),
                                        child: child,
                                      );
                                    },
                                    child: OverflowBox(
                                      alignment: Alignment.topLeft,
                                      minWidth: 0,
                                      minHeight: 0,
                                      maxWidth: double.infinity,
                                      maxHeight: double.infinity,
                                      child: SizedBox(
                                        width: preview.width.toDouble(),
                                        height: preview.height.toDouble(),
                                        child: RawImage(
                                          image: preview,
                                          fit: BoxFit.fill,
                                          filterQuality: FilterQuality.medium,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              else
                                const Center(
                                  child: CircularProgressIndicator(),
                                ),
                              // Frame + thirds, so the eye can line the card up.
                              IgnorePointer(
                                child: CustomPaint(
                                  painter: _CropGuidePainter(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
            child: Column(
              children: [
                Text(
                  _error ?? l10n.cardCropHint,
                  textAlign: TextAlign.center,
                  style: context.theme.typography.labelSmall.onSurfaceVariant
                      .copyWith(
                        color: _error == null
                            ? Colors.white70
                            : context.theme.colors.error,
                      ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: preview == null ? null : _reset,
                      icon: const Icon(LucideIcons.maximize, size: 16),
                      label: Text(l10n.cardCropReset),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CropGuidePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = Colors.white.withValues(alpha: 0.85);
    canvas.drawRect(
      Rect.fromLTWH(0.75, 0.75, size.width - 1.5, size.height - 1.5),
      border,
    );
    final third = Paint()
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.22);
    for (var i = 1; i < 3; i++) {
      canvas.drawLine(
        Offset(size.width * i / 3, 0),
        Offset(size.width * i / 3, size.height),
        third,
      );
      canvas.drawLine(
        Offset(0, size.height * i / 3),
        Offset(size.width, size.height * i / 3),
        third,
      );
    }
  }

  @override
  bool shouldRepaint(_CropGuidePainter oldDelegate) => false;
}
