// ignore_for_file: avoid_print
import 'dart:io';

import 'package:home_control/config/devices.dart';
import 'package:home_control/drivers/denon.dart';

Future<void> main() async {
  final cfg = HomeConfig();
  final d = cfg.denon();
  final info = await cfg.projector().info();
  print('PROJECTOR power=${info.power.name} fields=${info.fields}');
  print('PROJECTOR summary: ${info.summary}');

  var s = await d.query();
  print('DENON before: $s  volumeDb=${s.volumeDb} maxDb=${s.volumeMaxDb}');
  final startDb = s.volumeDb!;

  // Eco: cycle and restore
  final eco0 = s.eco!;
  for (final m in ['ON', 'AUTO', 'OFF', eco0]) {
    await d.setEco(m);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    print('ECO set $m -> reads ${(await d.query()).eco}');
  }

  // dB volume: set the same value it already has (no audible change), then +/- 0.5 and back
  await d.setVolumeDb(startDb);
  s = await d.query();
  print('VOLUME set ${startDb}dB -> reads ${s.volumeDb} dB');
  await d.setVolumeDb(startDb - 0.5);
  print('VOLUME -0.5 -> ${(await d.query()).volumeDb} dB');
  await d.setVolumeDb(startDb);
  print('VOLUME restored -> ${(await d.query()).volumeDb} dB');
  await d.setVolumeDb(5); // must clamp to 0 dB, never above
  print('VOLUME asked +5 dB -> ${(await d.query()).volumeDb} dB (must be <= 0)');
  await d.setVolumeDb(startDb);
  print('VOLUME restored -> ${(await d.query()).volumeDb} dB');

  // Remote keys: Info toggles the on-screen display; Back leaves menus. Harmless.
  await d.key(DenonKey.info);
  await Future<void>.delayed(const Duration(seconds: 2));
  await d.key(DenonKey.info);
  await d.key(DenonKey.back);
  print('KEYS info, info, back sent without error');

  // Zone 2: mute it first, switch on with NET, read back, switch off, unmute
  await d.send(['Z2MUON']);
  await d.zone2On('NET');
  await Future<void>.delayed(const Duration(seconds: 2));
  s = await d.query();
  print('ZONE2 on: z2On=${s.zone2On} source=${s.zone2Source}');
  await d.zone2Off();
  await Future<void>.delayed(const Duration(seconds: 1));
  s = await d.query();
  print('ZONE2 off: z2On=${s.zone2On}');
  await d.send(['Z2MUOFF']);
  print('DENON after: ${await d.query()}');
  exit(0);
}
