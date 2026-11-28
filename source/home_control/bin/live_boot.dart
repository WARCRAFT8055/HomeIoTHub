// ignore_for_file: avoid_print
// Live check: switch the AVR plug on and log exactly what the Denon answers while it boots.
//   dart run bin/live_boot.dart
import 'dart:io';

import 'package:home_control/config/devices.dart';

Future<void> main() async {
  final cfg = HomeConfig();
  final sw = Stopwatch()..start();
  String t() => '[${sw.elapsed.inSeconds.toString().padLeft(3)}s]';
  final plug = cfg.avrPlug();
  print('${t()} plug on: ${(await plug.status())['1']}');
  await plug.setSwitch(true, dp: HomeConfig.plugSwitchDp);
  print('${t()} plug switched on');
  final denon = cfg.denon();
  var up = false;
  for (var i = 0; i < 60 && !up; i++) {
    try {
      final lines = await denon.send(['PW?'], settle: const Duration(milliseconds: 500), connectTimeout: const Duration(seconds: 2));
      print('${t()} reply: $lines');
      if (lines.any((l) => l.startsWith('PW'))) up = true;
    } catch (e) {
      print('${t()} no connection (${e.toString().split(',').first})');
    }
    if (!up) await Future<void>.delayed(const Duration(seconds: 3));
  }
  if (!up) {
    print('Denon never answered');
    exit(1);
  }
  final raw = await denon.send(['PW?', 'MV?', 'MVMAX?', 'SI?', 'MU?', 'MS?', 'Z2?', 'ECO?', 'Z2MU?'], settle: const Duration(milliseconds: 400));
  print('${t()} full status: $raw');
  final names = await denon.send(['SSFUN ?'], settle: const Duration(milliseconds: 2000));
  print('${t()} SSFUN: $names');
  final flags = await denon.send(['SSSOD ?'], settle: const Duration(milliseconds: 2000));
  print('${t()} SSSOD: $flags');
  print('${t()} inputs(): ${(await denon.inputs()).map((i) => '${i.code}=${i.label}').join(', ')}');
  exit(0);
}
