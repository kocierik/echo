import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const screenshots = bool.fromEnvironment('SCREENSHOTS');

/// `make accessibility`: the screens' tap targets, labels and contrast, printed.
const accessibility = bool.fromEnvironment('A11Y');

/// With `make screenshots`, what is on screen now as an iPhone-sized picture in
/// build/screenshots/: light, then dark and large text where the test lets them change it.
/// In plain test runs it does nothing. What overflows is printed, not failed.
Future<void> screenshot(WidgetTester tester, String name) async {
  if (!screenshots && !accessibility) return;
  final view = tester.view;
  final dispatcher = tester.platformDispatcher;
  final onError = FlutterError.onError;
  // What the test set, back after the pictures
  final (size, ratio) = (view.physicalSize, view.devicePixelRatio);
  final (brightness, scale) = (dispatcher.platformBrightness, dispatcher.textScaleFactor);
  FlutterError.onError = (details) =>
      debugPrint('[screenshot $name] ${details.exceptionAsString().split('\n').first}');
  try {
    view
      ..physicalSize = const Size(1179, 2556)
      ..devicePixelRatio = 3;
    Uint8List? light;
    for (final (suffix, shade, textScale) in [
      ('', Brightness.light, 1.0),
      ('-dark', Brightness.dark, 1.0),
      ('-large', Brightness.light, 1.6),
    ]) {
      dispatcher
        ..platformBrightnessTestValue = shade
        ..textScaleFactorTestValue = textScale;
      // Not pumpAndSettle: a spinner never settles
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      if (accessibility && suffix.isEmpty) await _guidelines(tester, name);
      if (!screenshots) break;
      final png = await _capture(tester);
      // A test that fixes its theme or text size gets one picture
      if (light != null && listEquals(png, light)) continue;
      light ??= png;
      final file = File('build/screenshots/$name$suffix.png')..createSync(recursive: true);
      file.writeAsBytesSync(png);
    }
  } finally {
    FlutterError.onError = onError;
    view
      ..physicalSize = size
      ..devicePixelRatio = ratio;
    dispatcher
      ..platformBrightnessTestValue = brightness
      ..textScaleFactorTestValue = scale;
    await tester.pump();
  }
}

Future<Uint8List> _capture(WidgetTester tester) async {
  var box = tester.renderObject(find.byType(MaterialApp).first);
  while (!box.isRepaintBoundary) {
    box = box.parent!;
  }
  final layer = box.debugLayer! as OffsetLayer;
  return (await tester.runAsync(() async {
    final image = await layer.toImage(box.paintBounds);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return bytes!.buffer.asUint8List();
  }))!;
}

Future<void> _guidelines(WidgetTester tester, String name) async {
  final handle = tester.ensureSemantics();
  try {
    for (final guideline in [iOSTapTargetGuideline, labeledTapTargetGuideline, textContrastGuideline]) {
      final result = await guideline.evaluate(tester);
      if (result.passed) continue;
      for (final line in (result.reason ?? '').split('\n')) {
        if (line.trim().isNotEmpty) debugPrint('[a11y $name] $line');
      }
    }
  } finally {
    handle.dispose();
  }
}
