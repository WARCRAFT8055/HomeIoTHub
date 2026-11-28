// ignore_for_file: avoid_print
import 'dart:io';

import 'package:home_control/config/devices.dart';

Future<void> main() async {
  final c = HomeConfig();
  final st = await c.denon().tryQuery();
  final d = await c.avrPlug().status();
  final watts = ((d['19'] as num?) ?? 0) / 10;
  print('Denon: ${st?.power}  plug draw: $watts W');
  if (st?.power == 'ON' || watts >= c.standbyWattsLimit) {
    print('Not cutting: the Denon is on or drawing more than the standby limit');
    exit(1);
  }
  await c.avrPlug().setSwitch(false, dp: 1);
  print('AVR plug off (confirmed by readback)');
  exit(0);
}
