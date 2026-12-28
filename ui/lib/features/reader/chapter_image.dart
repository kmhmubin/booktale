import 'dart:io' show File;

import '../../l10n/l10n.dart';

import 'dart:math' show max;

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/components.dart';
import '../../theme/paper.dart';

const _screen = MethodChannel('booktale/screen');

/// An illustration inside a chapter (Figma 3.58): rounded, full width, with a caption; tap opens the viewer (3.59).
class ChapterImage extends StatelessWidget {
  const ChapterImage({super.key, required this.path, required this.online, this.onTapText});

  final String path;

  /// From a source site ("illustration from the source") rather than the book file.
  final bool online;

  /// Taps outside the picture keep working as page taps.
  final VoidCallback? onTapText;

  @override
  Widget build(BuildContext context) {
    // Decode at the width it's shown so long illustrated chapters scroll without decoding full-size bitmaps.
    final px = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          key: Key('chapter-image-$path'),
          onTap: () => Navigator.of(context).push(
            PageRouteBuilder<void>(
              opaque: false,
              transitionDuration: Motion.page,
              reverseTransitionDuration: Motion.page,
              pageBuilder: (_, _, _) => ImageViewer(path: path),
              transitionsBuilder: (_, a, _, child) => fadeIn(a, child),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: path.endsWith('.svg')
                ? SvgPicture.file(File(path), fit: BoxFit.fitWidth, errorBuilder: (_, _, _) => const SizedBox())
                : Image.file(
                    File(path),
                    cacheWidth: px,
                    fit: BoxFit.fitWidth,
                    errorBuilder: (_, _, _) => const SizedBox(height: 0),
                  ),
          ),
        ),
        const SizedBox(height: 8),
        GestureDetector(
          onTap: onTapText,
          child: Text(
            online ? l10n.tapToViewIllustrationFromThe : l10n.tapToView,
            style: Txt.footnote.copyWith(color: Palette.of(context).fg2),
          ),
        ),
      ],
    );
  }
}

/// Full-screen picture (Figma 3.59): pinch or double-tap to zoom, swipe down to close, Save and Share.
class ImageViewer extends StatefulWidget {
  const ImageViewer({super.key, required this.path, this.title, this.subtitle, this.actions});

  final String path;

  /// Centred over the picture (Figma 2.38 AI image: name · style).
  final String? title, subtitle;

  /// In place of Save and Share: (key, icon, label, onTap). A null onTap is drawn dimmed.
  final List<(String, String, String, VoidCallback?)>? actions;

  @override
  State<ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<ImageViewer> with SingleTickerProviderStateMixin {
  static const _bg = Color(0xFF0B0B0D);
  final _zoom = TransformationController();
  late final _anim = AnimationController(vsync: this, duration: Motion.quick);
  Animation<Matrix4>? _to;
  double _scale = 1;
  double _drag = 0; // swipe-down offset while not zoomed
  int _pointers = 0;

  void _lift() {
    _pointers = max(0, _pointers - 1);
    if (_pointers > 0 || _drag == 0) return;
    if (_drag.abs() > 120) {
      Navigator.of(context).pop();
    } else {
      setState(() => _drag = 0);
    }
  }

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() {
      final s = _zoom.value.getMaxScaleOnAxis();
      if ((s - _scale).abs() > 0.05) setState(() => _scale = s);
    });
    _anim.addListener(() => _zoom.value = _to!.value);
  }

  @override
  void dispose() {
    _anim.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _toggleZoom(TapDownDetails d) {
    final target = _scale > 1.05
        ? Matrix4.identity()
        : (Matrix4.identity()
            ..translateByDouble(-d.localPosition.dx, -d.localPosition.dy, 0, 1)
            ..scaleByDouble(2, 2, 1, 1));
    _to = Matrix4Tween(begin: _zoom.value, end: target).animate(CurvedAnimation(parent: _anim, curve: Motion.curve));
    _anim.forward(from: 0);
  }

  Future<void> _save() async {
    final ok = await _screen.invokeMethod<bool>('saveImage', widget.path).catchError((_) => false);
    if (!mounted) return;
    Toast.show(
      context,
      ok == true ? l10n.savedToPhotos : l10n.couldntSaveThePicture,
      icon: ok == true ? 'tick' : 'close',
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final fade = (1 - _drag.abs() / 400).clamp(0.0, 1.0);
    Widget action(String key, String icon, String label, VoidCallback? onTap) => GestureDetector(
      key: Key('viewer-$key'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? 0.45 : 1,
        child: SizedBox(
          width: 72,
          child: Column(
            children: [
              BtIcon(icon, size: 22, color: key == 'delete' ? const Color(0xFFFF6B5E) : Colors.white),
              const SizedBox(height: 6),
              Text(
                label,
                style: Txt.caption.copyWith(color: Colors.white),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
    final zoom = GestureDetector(
      onTap: () => _toggleZoom(TapDownDetails(localPosition: MediaQuery.sizeOf(context).center(Offset.zero))),
      child: Container(
        key: const Key('viewer-zoom'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(16)),
        child: Text(
          '${_scale < 1.05 ? 1 : (_scale * 10).round() / 10}×'.replaceAll('.0×', '×'),
          style: Txt.footnote.copyWith(color: Colors.white),
        ),
      ),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        key: const Key('image-viewer'),
        color: _bg.withValues(alpha: fade),
        child: Stack(
          children: [
            Positioned.fill(
              // Swipe down reads raw pointers: InteractiveViewer wins the gesture arena for one-finger drags.
              child: Listener(
                onPointerDown: (_) => _pointers++,
                onPointerMove: (e) {
                  if (_pointers == 1 && _scale <= 1.05) setState(() => _drag += e.delta.dy);
                },
                onPointerUp: (_) => _lift(),
                onPointerCancel: (_) => _lift(),
                child: GestureDetector(
                  onDoubleTapDown: _toggleZoom,
                  onDoubleTap: () {},
                  child: Transform.translate(
                    offset: Offset(0, _drag),
                    child: InteractiveViewer(
                      transformationController: _zoom,
                      maxScale: 4,
                      panEnabled: _scale > 1.05,
                      child: Center(
                        child: widget.path.endsWith('.svg')
                            ? SvgPicture.file(File(widget.path), width: double.infinity)
                            : Image.file(File(widget.path), fit: BoxFit.contain, width: double.infinity),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Opacity(
              opacity: fade,
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, pad.top + 12, 16, 0),
                child: Row(
                  children: [
                    GestureDetector(
                      key: const Key('viewer-close'),
                      onTap: () => Navigator.of(context).pop(),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), shape: BoxShape.circle),
                        child: const Center(child: BtIcon('close', size: 18, color: Colors.white)),
                      ),
                    ),
                    if (widget.title == null) ...[
                      const Spacer(),
                      zoom,
                      const Spacer(),
                      const SizedBox(width: 44),
                    ] else ...[
                      Expanded(
                        child: Column(
                          children: [
                            Text(widget.title!, style: Txt.headline.copyWith(color: Colors.white), maxLines: 1),
                            if (widget.subtitle != null)
                              Text(
                                widget.subtitle!,
                                style: Txt.caption.copyWith(color: Colors.white.withValues(alpha: 0.7)),
                                maxLines: 1,
                              ),
                          ],
                        ),
                      ),
                      zoom,
                    ],
                  ],
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: pad.bottom + 24,
              child: Opacity(
                opacity: fade,
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        action('save', 'download', l10n.save, _save),
                        if (widget.actions == null) ...[
                          const SizedBox(width: 24),
                          action(
                            'share',
                            'share',
                            l10n.share,
                            () => _screen.invokeMethod<void>('shareImage', widget.path).catchError((_) {}),
                          ),
                        ],
                        for (final (key, icon, label, onTap)
                            in widget.actions ?? const <(String, String, String, VoidCallback?)>[])
                          action(key, icon, label, onTap),
                      ],
                    ),
                    const SizedBox(height: 32),
                    Text(
                      l10n.pinchToZoomSwipeDownTo,
                      style: Txt.footnote.copyWith(color: Colors.white.withValues(alpha: 0.5)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
