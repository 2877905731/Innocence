import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:innocence_flutter/core/config/app_config.dart';
import 'glass_refractive_surface.dart';

// Android's accepted appearance predates the Harmony-only edge correction.
bool get _useOriginalAndroidLights => AppConfig.capabilities.isAndroidPhone;

/// Render the preview's lights once, sharing the resulting texture with panels.
class GlassMotionBackdrop extends StatefulWidget {
  const GlassMotionBackdrop({super.key, required this.child});
  final Widget child;
  @override
  State<GlassMotionBackdrop> createState() => _GlassMotionBackdropState();
}

class _GlassMotionBackdropState extends State<GlassMotionBackdrop>
    with WidgetsBindingObserver {
  final _scene = GlassLightScene();
  final _clock = Stopwatch();
  final _beams = _AndroidBeams();
  bool _memoryPressure = false;
  Timer? _timer;
  int? _motionFrame;
  Size _size = Size.zero;
  bool _foreground = true;
  bool _reduceMotion = false;
  bool _layoutPending = false;
  double _pixelRatio = 1;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final previousPixelRatio = _pixelRatio;
    final wasMoving = !_reduceMotion;
    _pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _syncMotion();
    if ((_reduceMotion && wasMoving) ||
        (previousPixelRatio != _pixelRatio &&
            (_reduceMotion || !_useOriginalAndroidLights))) {
      _renderScene();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncMotion();
  }

  void _syncMotion() {
    if (!_foreground ||
        _reduceMotion ||
        !TickerMode.valuesOf(context).enabled) {
      _stopMotion();
      return;
    }
    if (_timer != null) return;
    _clock.start();
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      // A delayed frame only needs the latest light positions. Do not
      // allocate intermediate textures while waiting for the display.
      _motionFrame ??= WidgetsBinding.instance.scheduleFrameCallback((_) {
        _motionFrame = null;
        if (mounted && _timer != null) _renderScene();
      });
    });
  }

  void _stopMotion() {
    _timer?.cancel();
    _timer = null;
    final pending = _motionFrame;
    if (pending != null) {
      WidgetsBinding.instance.cancelFrameCallbackWithId(pending);
      _motionFrame = null;
    }
    _clock.stop();
    _beams.clear();
  }

  @override
  void didHaveMemoryPressure() {
    _memoryPressure = true;
    _beams.clear();
    _scene.panelShadow.clear();
  }

  void _renderScene() {
    if (_size.isEmpty) return;
    final longestSide = math.max(_size.width, _size.height);
    final scale = _useOriginalAndroidLights
        ? math.min(1.0, 1440 / longestSide)
        : math.min(_pixelRatio, 2048 / longestSide);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);
    // Only cache textures for a moving, phone-sized Android viewport.
    // Static and downscaled scenes keep the original one-pass rendering.
    final reuse = _useOriginalAndroidLights &&
        !_memoryPressure &&
        _timer != null &&
        scale == 1 &&
        _size.shortestSide <= 640;
    _paintLights(canvas, _size, _reduceMotion ? 0 : _clock.elapsedMilliseconds,
        beams: reuse ? _beams : null);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(math.max(1, (_size.width * scale).ceil()),
        math.max(1, (_size.height * scale).ceil()));
    picture.dispose();
    _scene.replace(image, _size);
  }

  @override
  void dispose() {
    _stopMotion();
    WidgetsBinding.instance.removeObserver(this);
    _scene.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final size = constraints.biggest;
        if (!size.isFinite || size.isEmpty) {
          return ColoredBox(
              color: const Color(0xFF03042C), child: widget.child);
        }
        if (_size != size) {
          _beams.clear();
          _size = size;
          if (!_layoutPending) {
            _layoutPending = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _layoutPending = false;
              if (mounted) _renderScene();
            });
          }
        }
        return GlassLightSceneScope(
            scene: _scene,
            child: ClipRect(
              key: _scene.canvasKey,
              child: ColoredBox(
                  color: const Color(0xFF03042C),
                  child: Stack(fit: StackFit.expand, children: [
                    RepaintBoundary(
                        child: CustomPaint(painter: _ScenePainter(_scene))),
                    widget.child,
                  ])),
            ));
      });
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.scene) : super(repaint: scene);
  final GlassLightScene scene;
  @override
  void paint(Canvas canvas, Size size) {
    final image = scene.image;
    if (image == null) return;
    canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Offset.zero & size,
        Paint()
          ..filterQuality = _useOriginalAndroidLights
              ? FilterQuality.low
              : FilterQuality.medium);
  }

  @override
  bool shouldRepaint(_ScenePainter oldDelegate) => scene != oldDelegate.scene;
}

double _ease(int elapsed, int duration) {
  final t = (elapsed % duration) / duration;
  return Curves.easeInOut.transform((elapsed ~/ duration).isEven ? t : 1 - t);
}

double _lerp(double a, double b, double t) => a + (b - a) * t;

// Blurring is invariant in a beam's own coordinates. Keep three decorative
// images per active viewport, never any of the widgets painted over them.
class _AndroidBeams {
  final _images = <(Size, Gradient, double), ui.Image>{};

  void paint(Canvas canvas, Size size, Gradient gradient, double sigma,
      void Function(Canvas) draw) {
    final bounds = Rect.fromCenter(
            center: Offset.zero, width: size.width, height: size.height)
        .inflate(sigma * 4);
    final origin = bounds.topLeft;
    final image = _images.putIfAbsent((size, gradient, sigma), () {
      final recorder = ui.PictureRecorder();
      draw(Canvas(recorder)..translate(-origin.dx, -origin.dy));
      final picture = recorder.endRecording();
      try {
        return picture.toImageSync(bounds.width.ceil(), bounds.height.ceil());
      } finally {
        picture.dispose();
      }
    });
    canvas.drawImage(image, origin, Paint()..filterQuality = FilterQuality.low);
  }

  void clear() {
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
  }
}

void _paintLights(Canvas canvas, Size size, int elapsed,
    {_AndroidBeams? beams}) {
  final w = size.width;
  final h = size.height;
  final desktop = AppConfig.capabilities.usesPcLayout;
  canvas.drawColor(const Color(0xFF03042C), BlendMode.src);
  canvas.save();
  canvas.translate(w * .8, h * .18);
  canvas.scale(w / h, 1);
  final base = Rect.fromCircle(center: Offset.zero, radius: h * 1.7);
  canvas.drawCircle(
      Offset.zero,
      h * 1.7,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFF0A1051), Color(0x000A1051)],
          stops: [0, .58],
        ).createShader(base));
  canvas.restore();
  final broad = _ease(elapsed, 28000);
  final ray = _ease(elapsed, 24000);
  final horizon = _ease(elapsed, 32000);
  void light(
      {required Offset center,
      required Size dimensions,
      required double angle,
      required double scale,
      required double sigma,
      required Gradient gradient}) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle * math.pi / 180);
    canvas.scale(scale);
    void draw(Canvas target) =>
        _paintBeam(target, dimensions, gradient, sigma, desktop);
    if (beams == null) {
      draw(canvas);
    } else {
      beams.paint(canvas, dimensions, gradient, sigma, draw);
    }
    canvas.restore();
  }

  final broadSize = Size(w * (desktop ? 1.25 : 1),
      math.max(h * (desktop ? .32 : .24), desktop ? 208 : 160));
  light(
      center: Offset(
          w * (desktop ? -.375 : -.25) +
              broadSize.width / 2 +
              w * _lerp(-.08, .28, broad),
          h * (desktop ? .42 : .46) +
              broadSize.height / 2 +
              h * _lerp(.10, -.20, broad)),
      dimensions: broadSize,
      angle: _lerp(-28, -16, broad),
      scale: _lerp(.9, 1.15, broad),
      sigma: 40,
      gradient: const LinearGradient(colors: [
        Colors.transparent,
        Color(0xCCB629F5),
        Color(0xFF935AF0),
        Color(0xFF6A4DFB),
        Color(0xED2D2CFF),
        Colors.transparent
      ], stops: [
        0,
        .18,
        .40,
        .57,
        .78,
        1
      ]));
  final raySize = Size(w * (desktop ? 1.12 : .92),
      math.max(h * (desktop ? .095 : .07), desktop ? 54 : 40));
  light(
      center: Offset(
          w * (desktop ? .07 : .17) +
              raySize.width / 2 +
              w * _lerp(-.20, .07, ray),
          h * (desktop ? .535 : .55) +
              raySize.height / 2 +
              h * _lerp(.23, -.17, ray)),
      dimensions: raySize,
      angle: _lerp(-31, -19, ray),
      scale: 1,
      sigma: 22,
      gradient: const LinearGradient(colors: [
        Colors.transparent,
        Color(0xFFF897FE),
        Color(0xFFC78DFF),
        Color(0xFF935AF0),
        Color(0xFF483ACC),
        Color(0x992D2CFF),
        Colors.transparent
      ], stops: [
        0,
        .22,
        .37,
        .54,
        .72,
        .84,
        1
      ]));
  final blueSize = Size(
      math.max(w * (desktop ? .68 : .55), desktop ? 500 : 420),
      h * (desktop ? .50 : .40));
  light(
      center: Offset(
          w * (desktop ? .565 : .63) +
              blueSize.width / 2 +
              w * _lerp(.10, -.40, horizon),
          h * (desktop ? .20 : .25) +
              blueSize.height / 2 +
              h * _lerp(-.08, .35, horizon)),
      dimensions: blueSize,
      angle: 0,
      scale: _lerp(.9, 1.2, horizon),
      sigma: 36,
      gradient: const RadialGradient(
          colors: [Color(0xDC2D2CFF), Color(0xB3172090), Color(0x00172090)],
          stops: [0, .38, .72]));
}

void _paintBeam(Canvas canvas, Size dimensions, Gradient gradient, double sigma,
    bool desktop) {
  final rect = Rect.fromCenter(
      center: Offset.zero, width: dimensions.width, height: dimensions.height);
  final paint = Paint();
  if (_useOriginalAndroidLights) {
    paint.imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);
  }
  if (desktop) {
    paint.colorFilter = const ColorFilter.matrix([
      1.197,
      -.179,
      -.018,
      0,
      0,
      -.053,
      1.071,
      -.018,
      0,
      0,
      -.053,
      -.179,
      1.232,
      0,
      0,
      0,
      0,
      0,
      1,
      0,
    ]);
  }
  final featherBounds = rect.inflate(sigma * 3);
  canvas.saveLayer(
      _useOriginalAndroidLights ? rect.inflate(sigma * 4) : featherBounds,
      paint);
  if (gradient is RadialGradient) {
    canvas.save();
    canvas.scale(dimensions.width / dimensions.height, 1);
    final circle = Rect.fromCircle(
        center: Offset.zero,
        radius:
            dimensions.height / 2 + (_useOriginalAndroidLights ? 0 : sigma));
    canvas.drawOval(circle, Paint()..shader = gradient.createShader(circle));
    canvas.restore();
  } else if (_useOriginalAndroidLights) {
    canvas.drawOval(rect, Paint()..shader = gradient.createShader(rect));
  } else {
    canvas.drawRect(
        featherBounds,
        Paint()
          ..isAntiAlias = false
          ..shader = gradient.createShader(rect));
    // A continuous Gaussian-profile mask gives the ellipse a soft edge at
    // the actual texture resolution. Large ImageFilter.blur kernels can be
    // reduced to coarse tiles by the HarmonyOS renderer before upscaling.
    final radius = dimensions.height / 2;
    final outerRadius = radius + sigma * 3;
    final stops = <double>[0];
    final colors = <Color>[Colors.white];
    const samples = [
      (-3.0, .99865),
      (-2.0, .97725),
      (-1.0, .84134),
      (0.0, .5),
      (1.0, .15866),
      (2.0, .02275),
    ];
    for (final (distance, opacity) in samples) {
      final stop = (radius + distance * sigma) / outerRadius;
      if (stop > 0 && stop < 1) {
        stops.add(stop);
        colors.add(Colors.white.withValues(alpha: opacity));
      }
    }
    stops.add(1);
    colors.add(Colors.transparent);
    canvas.save();
    canvas.scale(featherBounds.width / featherBounds.height, 1);
    final maskBounds =
        Rect.fromCircle(center: Offset.zero, radius: outerRadius);
    canvas.drawRect(
        maskBounds.inflate(2),
        Paint()
          ..isAntiAlias = false
          ..blendMode = BlendMode.dstIn
          ..shader = RadialGradient(colors: colors, stops: stops)
              .createShader(maskBounds));
    canvas.restore();
  }
  canvas.restore();
}
