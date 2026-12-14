import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:innocence_flutter/core/config/app_config.dart';
import 'package:innocence_flutter/core/widgets/glass_motion_backdrop.dart';
import 'package:innocence_flutter/core/widgets/glass_refractive_surface.dart';

class _PaintCounter extends CustomPainter {
  int paints = 0;

  @override
  void paint(Canvas canvas, Size size) {
    paints++;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_PaintCounter oldDelegate) => oldDelegate != this;
}

void main() {
  testWidgets('shared Android shadow preserves the original edges and offset',
      (tester) async {
    await tester.runAsync(() async {
      final scene = GlassLightScene();
      final created = <ui.Image>[];
      // Widget tests normally replace the blur with a solid debug shadow.
      final disabled = debugDisableShadows;
      debugDisableShadows = false;
      final previous = ui.Image.onCreate;
      ui.Image.onCreate = (image) {
        previous?.call(image);
        created.add(image);
      };
      try {
        Future<Uint8List> render(Size size, double scale, bool cached) async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder)
            ..scale(scale)
            ..translate(60, 60);
          if (cached) {
            scene.panelShadow.paint(canvas, size);
          } else {
            const decoration = BoxDecoration(
              borderRadius: BorderRadius.all(Radius.circular(15)),
              boxShadow: [
                BoxShadow(
                    color: Color(0x16000000),
                    blurRadius: 30,
                    offset: Offset(0, 10)),
              ],
            );
            final painter = decoration.createBoxPainter();
            painter.paint(canvas, Offset.zero, ImageConfiguration(size: size));
            painter.dispose();
          }
          final picture = recorder.endRecording();
          final result = await picture.toImage(
            ((size.width + 120) * scale).ceil(),
            ((size.height + 140) * scale).ceil(),
          );
          final data = (await result.toByteData())!.buffer.asUint8List();
          result.dispose();
          picture.dispose();
          return data;
        }

        for (final size in [
          const Size(343, 210),
          const Size(374, 380),
          const Size(240, 64)
        ]) {
          for (final scale in [1.0, 2.625]) {
            final reference = await render(size, scale, false);
            final actual = await render(size, scale, true);
            var peak = 0;
            var total = 0;
            for (var i = 3; i < reference.length; i += 4) {
              final error = (reference[i] - actual[i]).abs();
              if (error > peak) peak = error;
              total += error;
            }
            expect(peak, lessThanOrEqualTo(2));
            expect(4 * total / reference.length, lessThan(0.25));
          }
        }
        expect(created.where((image) => !image.debugDisposed), hasLength(1));
      } finally {
        debugDisableShadows = disabled;
        ui.Image.onCreate = previous;
        scene.dispose();
      }
      expect(created.every((image) => image.debugDisposed), isTrue);
    });
  }, skip: !AppConfig.capabilities.isAndroidPhone);

  testWidgets('Android reuses only the three moving lights and releases them',
      (tester) async {
    final previous = ui.Image.onCreate;
    final created = <ui.Image>[];
    ui.Image.onCreate = (image) {
      previous?.call(image);
      created.add(image);
    };
    addTearDown(() => ui.Image.onCreate = previous);
    late GlassLightScene scene;
    Widget host(double width, {bool reduced = false}) => MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Center(
              child: SizedBox(
                width: width,
                height: 400,
                child: GlassMotionBackdrop(child: Builder(builder: (context) {
                  scene = GlassLightSceneScope.maybeOf(context)!;
                  return const SizedBox.expand();
                })),
              ),
            ),
          ),
        );

    List<ui.Image> beams() => created
        .where((image) => !image.debugDisposed && image != scene.image)
        .toList();

    await tester.pumpWidget(host(240));
    await tester.pump();
    final first = beams();
    expect(first, hasLength(3));
    for (int i = 0; i < 5; i++) {
      final old = scene.image;
      await tester.pump(const Duration(milliseconds: 40));
      expect(scene.image, isNot(same(old)));
      expect(beams(), orderedEquals(first));
    }
    await tester.pumpWidget(host(280));
    await tester.pump();
    expect(first.every((image) => image.debugDisposed), isTrue);
    expect(beams(), hasLength(3));
    await tester.pumpWidget(host(280, reduced: true));
    await tester.pump();
    expect(beams(), isEmpty);
    final fixed = scene.image;
    await tester.pump(const Duration(milliseconds: 100));
    expect(scene.image, same(fixed));

    await tester.pumpWidget(host(280));
    await tester.pump(const Duration(milliseconds: 40));
    final active = beams();
    expect(active, hasLength(3));
    tester.binding.handleMemoryPressure();
    await tester.pump(const Duration(milliseconds: 40));
    expect(active.every((image) => image.debugDisposed), isTrue);
    expect(beams(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(created.every((image) => image.debugDisposed), isTrue);
  }, skip: !AppConfig.capabilities.isAndroidPhone);

  testWidgets('moving glass lights do not repaint unchanged Android content',
      (tester) async {
    final counter = _PaintCounter();
    late GlassLightScene scene;
    final value = ValueNotifier<int>(0);
    addTearDown(value.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: 160,
          height: 240,
          child: GlassMotionBackdrop(child: Builder(builder: (context) {
            scene = GlassLightSceneScope.maybeOf(context)!;
            return GlassRefractiveSurface(
              child: CustomPaint(
                painter: counter,
                child: ValueListenableBuilder<int>(
                  valueListenable: value,
                  builder: (_, count, __) => Text('count $count'),
                ),
              ),
            );
          })),
        ),
      ),
    ));
    // Wait for the asynchronous shader load, not the blur fallback.
    for (var i = 0; i < 50; i++) {
      await tester.pump();
      if (!tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled) {
        break;
      }
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
        isFalse);
    final painted = counter.paints;
    expect(painted, greaterThan(0));
    var updates = 0;
    scene.addListener(() => updates++);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 33));
    }
    expect(updates, 6);
    expect(counter.paints, painted);
    value.value++;
    await tester.pump();
    expect(find.text('count 1'), findsOneWidget);
    expect(counter.paints, greaterThan(painted));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  }, skip: !AppConfig.capabilities.isAndroidPhone);

  testWidgets(
      'refraction changes sampled beam geometry and follows scene origin',
      (tester) async {
    await tester.runAsync(() async {
      final program =
          await ui.FragmentProgram.fromAsset('shaders/glass_refraction.frag');
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      for (var x = 0; x < 256; x++) {
        canvas.drawRect(Rect.fromLTWH(x.toDouble(), 0, 1, 160),
            Paint()..color = Color.fromARGB(255, x, 0, 255 - x));
      }
      for (var y = 0; y < 160; y++) {
        canvas.drawRect(
            Rect.fromLTWH(0, y.toDouble(), 256, 1),
            Paint()
              ..color = Color.fromARGB(255, 0, y, 0)
              ..blendMode = BlendMode.plus);
      }
      final picture = recorder.endRecording();
      final texture = picture.toImageSync(256, 160);
      picture.dispose();
      Future<Uint8List> render(double strength, double origin,
          {double originY = 20, bool reuseLightSamples = false}) async {
        final shader = program.fragmentShader();
        final uniforms = [
          120.0,
          100.0,
          256.0,
          160.0,
          origin,
          originY,
          15.0,
          strength,
          reuseLightSamples ? 1.0 : 0.0,
        ];
        for (var i = 0; i < uniforms.length; i++) {
          shader.setFloat(i, uniforms[i]);
        }
        shader.setImageSampler(0, texture);
        final output = ui.PictureRecorder();
        Canvas(output).drawRect(
            const Rect.fromLTWH(0, 0, 120, 100), Paint()..shader = shader);
        final resultPicture = output.endRecording();
        final image = await resultPicture.toImage(120, 100);
        final bytes = (await image.toByteData())!.buffer.asUint8List();
        image.dispose();
        resultPicture.dispose();
        shader.dispose();
        return bytes;
      }

      final plain = await render(0, 40);
      final refracted = await render(1, 40);
      final mobile = await render(1, 40, reuseLightSamples: true);
      var maxError = 0;
      for (var i = 0; i < refracted.length; i++) {
        final delta = (mobile[i] - refracted[i]).abs();
        if (delta > maxError) maxError = delta;
      }
      expect(maxError, lessThanOrEqualTo(2));
      final moved = await render(0, 70);
      final movedDown = await render(0, 40, originY: 40);
      int red(Uint8List bytes, int x, int y) => bytes[(y * 120 + x) * 4];
      int green(Uint8List bytes, int x, int y) => bytes[(y * 120 + x) * 4 + 1];
      // Zero strength samples the actual scene, including its global origin.
      expect(red(plain, 60, 50), closeTo(100, 2));
      expect(red(moved, 60, 50) - red(plain, 60, 50), closeTo(30, 2));
      expect(green(plain, 60, 50), closeTo(70, 2));
      expect(green(movedDown, 60, 50) - green(plain, 60, 50), closeTo(20, 2));
      var changed = 0;
      for (var i = 0; i < plain.length; i += 4) {
        if ((plain[i] - refracted[i]).abs() > 3) changed++;
        expect(refracted[i + 3], 255);
      }
      expect(changed, greaterThan(120 * 100 * .5));
      // Refraction is spatially varying; it cannot be a single hue/brightness filter.
      expect(red(refracted, 4, 50) - red(plain, 4, 50),
          isNot(red(refracted, 60, 50) - red(plain, 60, 50)));
      texture.dispose();
    });
  });

  testWidgets('surface without a light scene keeps readable interactive frost',
      (tester) async {
    var tapped = false;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: GlassRefractiveSurface(
      child: TextButton(
          onPressed: () => tapped = true, child: const Text('Action')),
    ))));
    expect(find.byType(BackdropFilter), findsOneWidget);
    await tester.tap(find.text('Action'));
    expect(tapped, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'delayed glass frames publish one texture and respect ticker mode',
      (tester) async {
    late GlassLightScene scene;
    Widget view(bool enabled) => MaterialApp(
        home: TickerMode(
            enabled: enabled,
            child: Center(
                child: SizedBox(
                    width: 160,
                    height: 240,
                    child:
                        GlassMotionBackdrop(child: Builder(builder: (context) {
                      scene = GlassLightSceneScope.maybeOf(context)!;
                      return const SizedBox.expand();
                    }))))));
    await tester.pumpWidget(view(true));
    await tester.pump();
    var published = 0;
    scene.addListener(() => published++);
    await tester.pump(const Duration(milliseconds: 330));
    expect(published, 1);
    await tester.pump(const Duration(milliseconds: 33));
    expect(published, 2);
    await tester.pumpWidget(view(false));
    await tester.pump(const Duration(milliseconds: 330));
    expect(published, 2);
    await tester.pumpWidget(view(true));
    await tester.pump(const Duration(milliseconds: 33));
    expect(published, 3);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion holds the shared scene and resizing replaces it',
      (tester) async {
    GlassLightScene? scene;
    Widget view(double width, {double pixelRatio = 1, double keyboard = 0}) =>
        MaterialApp(
            home: MediaQuery(
          data: MediaQueryData(
              disableAnimations: true,
              devicePixelRatio: pixelRatio,
              viewInsets: EdgeInsets.only(bottom: keyboard)),
          child: Center(
              child: SizedBox(
            width: width,
            height: 300,
            child: GlassMotionBackdrop(child: Builder(builder: (context) {
              scene = GlassLightSceneScope.maybeOf(context);
              return const SizedBox.expand();
            })),
          )),
        ));
    await tester.pumpWidget(view(400));
    await tester.pump();
    final first = scene!.image;
    expect(first, isNotNull);
    await tester.pump(const Duration(seconds: 1));
    expect(identical(scene!.image, first), isTrue);
    await tester.pumpWidget(view(400, keyboard: 120));
    await tester.pump();
    expect(identical(scene!.image, first), isTrue);
    await tester.pumpWidget(view(500));
    await tester.pump();
    expect(scene!.size, const Size(500, 300));
    expect(identical(scene!.image, first), isFalse);
    final resized = scene!.image;
    await tester.pumpWidget(view(500, pixelRatio: 2));
    await tester.pump();
    final originalAndroid = AppConfig.capabilities.isAndroidPhone;
    expect(scene!.image!.width, originalAndroid ? 500 : 1000);
    expect(scene!.image!.height, originalAndroid ? 300 : 600);
    expect(identical(scene!.image, resized), isFalse);
    await tester.pumpWidget(view(500, pixelRatio: 8));
    await tester.pump();
    expect(scene!.image!.width, originalAndroid ? 500 : 2048);
    final capped = scene!.image;
    await tester.pump(const Duration(seconds: 1));
    expect(identical(scene!.image, capped), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
