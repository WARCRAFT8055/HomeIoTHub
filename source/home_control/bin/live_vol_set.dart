// ignore_for_file: avoid_print
import 'dart:io';

import 'package:home_control/config/devices.dart';

/// dart run bin/live_vol_set.dart -45   (only ever moves to a value at or below the current one)
Future<void> main(List<String> args) async {
  final target = double.parse(args.first);
  final d = HomeConfig().denon();
  final now = (await d.query()).volumeDb!;
  if (target > now) {
    print('Refusing to raise the volume from $now to $target dB');
    exit(1);
  }
  await d.setVolumeDb(target);
  print('Volume now ${(await d.query()).volumeDb} dB');
  exit(0);
}
