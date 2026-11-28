// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:home_control/config/devices.dart';
import 'package:home_control/drivers/wled.dart';

Future<void> main() async {
  final cfg = HomeConfig();
  final gang = cfg.gang();
  print('gang before: ${await gang.status()}');
  await gang.setSwitch(true, dp: HomeConfig.gangWled);
  final w = cfg.wled();
  for (var i = 0; i < 20; i++) {
    if (await w.reachable()) break;
    await Future<void>.delayed(const Duration(seconds: 2));
  }
  print('state: ${(await w.state()).on}');
  // fetch raw info to see version and effect counts
  final c = HttpClient();
  final r = await (await c.getUrl(Uri.parse('http://${cfg.wledHost}/json/info'))).close();
  final info = jsonDecode(await r.transform(utf8.decoder).join()) as Map<String, dynamic>;
  print('ver=${info['ver']} fxcount=${info['fxcount']} palcount=${info['palcount']} leds=${info['leds']?['count']} name=${info['name']}');
  for (final t in wledThemes) {
    try {
      await w.applyTheme(t);
      print('theme ${t.name}: ok');
    } catch (e) {
      print('theme ${t.name}: FAILED $e');
    }
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  exit(0);
}
