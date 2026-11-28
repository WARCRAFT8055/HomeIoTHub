// ignore_for_file: avoid_print
// Runs a real scene against the real devices with the same code the app uses.
//   dart run bin/live_scene.dart wake|shutdown [pc]
import 'dart:io';

import 'package:home_control/config/devices.dart';
import 'package:home_control/core/scene_devices.dart';
import 'package:home_control/core/scenes.dart';

Future<void> main(List<String> args) async {
  final cfg = HomeConfig();
  final sw = Stopwatch()..start();
  final runner = SceneRunner(cfg, RealDevices(cfg), (level, text) {
    final tag = switch (level) { LogLevel.ok => 'ok  ', LogLevel.warn => 'WARN', LogLevel.error => 'ERR ', LogLevel.info => '    ' };
    print('[${sw.elapsed.inSeconds.toString().padLeft(3)}s] $tag $text');
  }, CancelToken());
  final withPc = args.contains('pc');
  final r = args.first == 'wake' ? await runner.wake(withPc: withPc) : await runner.shutdown(withPc: withPc);
  print('RESULT ${r.name}: ok=${r.ok} warnings=${r.warnings} in ${sw.elapsed.inSeconds}s');
  exit(0);
}
