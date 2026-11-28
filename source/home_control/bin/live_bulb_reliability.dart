// ignore_for_file: avoid_print
import 'dart:io';

import 'package:home_control/config/devices.dart';

Future<void> main() async {
  final b = HomeConfig().bulb();
  var ok = 0;
  final sw = Stopwatch();
  for (var i = 1; i <= 15; i++) {
    sw.reset();
    sw.start();
    try {
      final d = await b.status();
      ok++;
      print('$i ok  ${sw.elapsedMilliseconds} ms  on=${d['20']} bri=${d['22']}');
    } catch (e) {
      print('$i FAIL ${sw.elapsedMilliseconds} ms  ${e.toString().split('(').first}');
    }
    await Future<void>.delayed(const Duration(seconds: 2));
  }
  print('$ok / 15 succeeded');
  exit(0);
}
