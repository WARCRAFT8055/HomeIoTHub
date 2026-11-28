// ignore_for_file: avoid_print
import 'dart:io';

import 'package:home_control/config/devices.dart';
import 'package:home_control/drivers/wled.dart';

Future<void> main() async {
  final w = HomeConfig().wled();
  final before = await w.state();
  print('before: on=${before.on} bri=${before.brightness} fx=${before.effect} pal=${before.palette} sx=${before.speed} ix=${before.intensity}');
  final fx = await w.effects();
  final pal = await w.palettes();
  print('effects=${fx.length} (e.g. ${fx.skip(36).take(3).join(', ')})  palettes=${pal.length}');
  Future<void> t(String what, Future<void> Function() f) async {
    try {
      await f();
      print('$what: ok');
    } catch (e) {
      print('$what: FAILED $e');
    }
    await Future<void>.delayed(const Duration(milliseconds: 700));
  }

  for (final th in wledThemes) {
    await t('theme ${th.name}', () => w.applyTheme(th));
  }
  await t('solid colour red', () => w.setColor(255, 0, 0));
  await t('effect 38 (${fx[38]})', () => w.setEffect(38));
  await t('palette 50 (${pal[50]})', () => w.setPalette(50));
  await t('speed 60', () => w.setSpeed(60));
  await t('intensity 200', () => w.setIntensity(200));
  await t('brightness 80', () => w.setBrightness(80));
  await t('power off', () => w.setPower(false));
  await t('power on', () => w.setPower(true));
  // idle a while then again (the "after a while" case)
  await Future<void>.delayed(const Duration(seconds: 20));
  await t('theme after 20s idle', () => w.applyTheme(wledThemes[1]));
  // put back what it was
  await t('restore', () async {
    await w.setEffect(before.effect);
    await w.setPalette(before.palette);
    await w.setSpeed(before.speed);
    await w.setIntensity(before.intensity);
    await w.setBrightness(before.brightness);
  });
  final after = await w.state();
  print('after: on=${after.on} bri=${after.brightness} fx=${after.effect} pal=${after.palette}');
  exit(0);
}
