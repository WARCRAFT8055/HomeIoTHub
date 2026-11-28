// Read-only probe of every device, using the real drivers.
//   dart run bin/probe.dart
import 'dart:io';

import 'package:home_control/config/devices.dart';
import 'package:home_control/drivers/epson.dart';

Future<void> main(List<String> args) async {
  final cfg = HomeConfig();
  Future<void> step(String name, Future<Object?> Function() f) async {
    stdout.write('${name.padRight(18)} ');
    try {
      print(await f());
    } catch (e) {
      print('ERROR $e');
    }
  }

  await step('Denon', () => cfg.denon().query());
  await step('Denon inputs', () async => (await cfg.denon().inputs()).map((i) => '${i.code}=${i.label}').join(', '));
  await step('Epson power', () async => (await cfg.projector().power()).name);
  await step('WLED', () async {
    final s = await cfg.wled().state();
    return 'on=${s.on} bri=${s.brightness} fx=${s.effect} pal=${s.palette}';
  });
  await step('AVR plug (3.5)', () async {
    final d = await cfg.avrPlug().status();
    return 'on=${d['1']} ${(d['19'] as num) / 10} W ${(d['20'] as num) / 10} V';
  });
  await step('2-gang (3.5)', () async {
    final d = await cfg.gang().status();
    return 'stereo(ch1)=${d['1']} wled(ch2)=${d['2']}';
  });
  await step('Bulb (3.3)', () async {
    final d = await cfg.bulb().status();
    return 'on=${d['20']} mode=${d['21']} bright=${d['22']}';
  });
  exit(0);
}

// Keep the import used when running without EpsonPower references.
// ignore: unused_element
EpsonPower? _unused;
