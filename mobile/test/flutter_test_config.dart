import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:echo_app/theme/app_theme.dart';

import 'support/screenshot.dart';

/// Plain runs keep the test font. `make screenshots` (SCREENSHOTS=true) loads real fonts and
/// writes the pictures taken by [screenshot] to build/screenshots/.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  if (screenshots) {
    await _loadFonts();
    WidgetsApp.debugAllowBannerOverride = false;
    AppTheme.debugFontFamily = 'Roboto';
  }
  await testMain();
}

Future<void> _loadFonts() async {
  final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/sdks/flutter';
  final material = '$sdk/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(File(file).readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await loader.load();
  }

  // Roboto stands in for the iPhone's San Francisco: the theme names no family
  final roboto = [for (final w in ['Regular', 'Medium', 'Bold']) '$material/Roboto-$w.ttf'];
  for (final family in ['Roboto', 'CupertinoSystemText', 'CupertinoSystemDisplay']) {
    await load(family, roboto);
  }
  await load('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
  await load('Archivo', [
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) 'assets/fonts/Archivo-$w.ttf',
  ]);
  await load('Archivo Expanded', ['assets/fonts/ArchivoExpanded-Bold.ttf']);
  final packages = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync());
  final cupertino = (packages['packages'] as List)
      .firstWhere((p) => p['name'] == 'cupertino_icons')['rootUri'] as String;
  await load('packages/cupertino_icons/CupertinoIcons',
      [Uri.parse('$cupertino/').resolve('assets/CupertinoIcons.ttf').toFilePath()]);
}
