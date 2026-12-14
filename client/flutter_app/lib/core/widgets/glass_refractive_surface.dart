import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:innocence_flutter/core/config/app_config.dart';

/// One background texture per canvas, shared by all its glass surfaces. It
/// contains only the decorative lights, never text or account content.
class GlassLightScene extends ChangeNotifier {
  final canvasKey = GlobalKey();
  final panelShadow = GlassPanelShadow();
  ui.Image? image;
  Size size = Size.zero;

  void replace(ui.Image next, Size nextSize) {
    final previous = image;
    image = next;
    size = nextSize;
    notifyListeners();
    // The previous texture can still be referenced by this frame's display list.
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  @override
  void dispose() {
    panelShadow.clear();
    final previous = image;
    image = null;
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
    super.dispose();
  }
}

/// The shadow has fixed corners and straight edges. A single nine-patch keeps
/// scrolling cards from applying a new blur mask to every visible rectangle.
class GlassPanelShadow extends CustomPainter {
  static const radius = 15.0;
  static const shadow = BoxShadow(
    color: Color(0x16000000),
    blurRadius: 30,
    offset: Offset(0, 10),
  );
  static const _corner = 64.0;
  static const _shape = 2 * _corner + 2;
  static final _margin = (shadow.blurSigma * 3).ceilToDouble();
  ui.Image? _image;

  ui.Image _createImage() {
    final recorder = ui.PictureRecorder();
    final rect = Rect.fromLTWH(_margin, _margin, _shape, _shape);
    Canvas(recorder).drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(radius)),
      shadow.toPaint(),
    );
    final picture = recorder.endRecording();
    final pixels = (_shape + 2 * _margin).toInt();
    try {
      return picture.toImageSync(pixels, pixels);
    } finally {
      picture.dispose();
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = shadow.offset & size;
    if (size.shortestSide < 2 * _corner) {
      // Do not squash overlapping corners on short tiles.
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(radius)),
        shadow.toPaint(),
      );
      return;
    }
    final edge = _margin + _corner;
    canvas.drawImageNine(
      _image ??= _createImage(),
      Rect.fromLTWH(edge, edge, 2, 2),
      rect.inflate(_margin),
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  void clear() {
    _image?.dispose();
    _image = null;
  }

  @override
  bool shouldRepaint(GlassPanelShadow oldDelegate) => oldDelegate != this;
}

class GlassLightSceneScope extends InheritedWidget {
  const GlassLightSceneScope({
    super.key,
    required this.scene,
    required super.child,
  });

  final GlassLightScene scene;

  static GlassLightScene? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassLightSceneScope>()?.scene;

  @override
  bool updateShouldNotify(GlassLightSceneScope oldWidget) =>
      scene != oldWidget.scene;
}

/// Refracts the same background texture displayed by GlassMotionBackdrop.
/// Canvas shaders support Windows/Skia as well as Android/Impeller; an
/// ImageFilter.shader would exclude the Windows backend.
class GlassRefractiveSurface extends StatefulWidget {
  const GlassRefractiveSurface({
    super.key,
    required this.child,
    this.radius = 15,
    this.strength = 1,
  });

  final Widget child;
  final double radius;
  final double strength;

  @override
  State<GlassRefractiveSurface> createState() => _GlassRefractiveSurfaceState();
}

class _GlassRefractiveSurfaceState extends State<GlassRefractiveSurface> {
  static Future<ui.FragmentProgram>? _program;
  final _paintKey = GlobalKey();
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _loadShader();
  }

  Future<void> _loadShader() async {
    try {
      final program = await (_program ??= ui.FragmentProgram.fromAsset(
        'shaders/glass_refraction.frag',
      ));
      if (mounted) setState(() => _shader = program.fragmentShader());
    } catch (error) {
      _program = null;
      // Keep readable frosted content if an asset/backend cannot load the shader.
      debugPrint('Glass refraction shader unavailable: ${error.runtimeType}');
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scene = GlassLightSceneScope.maybeOf(context);
    final shader = _shader;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      // Keep the child's element tree stable while the shader loads: changing
      // wrappers here would reset forms, focus and in-flight progress animations.
      child: BackdropFilter(
        enabled: scene == null || shader == null,
        filter: ui.ImageFilter.blur(sigmaX: 26, sigmaY: 26),
        child: CustomPaint(
          key: _paintKey,
          painter: scene == null || shader == null
              ? null
              : _RefractionPainter(
                  scene: scene,
                  shader: shader,
                  paintKey: _paintKey,
                  radius: widget.radius,
                  strength: widget.strength,
                ),
          // Only the refraction tracks each light frame. Keep the boundary
          // inside the painter so scrolling still updates its canvas origin.
          child: AppConfig.capabilities.isAndroidPhone
              ? RepaintBoundary(child: widget.child)
              : widget.child,
        ),
      ),
    );
  }
}

class _RefractionPainter extends CustomPainter {
  _RefractionPainter({
    required this.scene,
    required this.shader,
    required this.paintKey,
    required this.radius,
    required this.strength,
  }) : super(repaint: scene);

  final GlassLightScene scene;
  final ui.FragmentShader shader;
  final GlobalKey paintKey;
  final double radius;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final image = scene.image;
    final sourceBox = scene.canvasKey.currentContext?.findRenderObject();
    final panelBox = paintKey.currentContext?.findRenderObject();
    if (image == null ||
        sourceBox is! RenderBox ||
        panelBox is! RenderBox ||
        size.isEmpty ||
        scene.size.isEmpty) {
      return;
    }
    // Resolve at paint time, so scrolling, resizing and hover transforms keep
    // the beam anchored to the canvas instead of restarting inside each card.
    final origin = panelBox.localToGlobal(Offset.zero, ancestor: sourceBox);
    final uniforms = [
      size.width,
      size.height,
      scene.size.width,
      scene.size.height,
      origin.dx,
      origin.dy,
      radius,
      strength,
      AppConfig.capabilities.isAndroidPhone ? 1.0 : 0.0,
    ];
    for (var index = 0; index < uniforms.length; index++) {
      shader.setFloat(index, uniforms[index]);
    }
    shader.setImageSampler(0, image);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_RefractionPainter oldDelegate) =>
      scene != oldDelegate.scene ||
      shader != oldDelegate.shader ||
      radius != oldDelegate.radius ||
      strength != oldDelegate.strength;
}
