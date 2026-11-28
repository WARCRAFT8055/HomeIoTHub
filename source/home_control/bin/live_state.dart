// ignore_for_file: avoid_print
import 'dart:io';

import 'package:home_control/config/devices.dart';

Future<void> main() async {
  final c = HomeConfig();
  try {
    final w = await c.wled().state();
    final fx = await c.wled().effects();
    final pal = await c.wled().palettes();
    print('WLED on=${w.on} bri=${w.brightness} effect=${w.effect} (${fx[w.effect]}) palette=${w.palette} (${pal[w.palette]}) speed=${w.speed} intensity=${w.intensity}');
  } catch (e) {
    print('WLED: $e');
  }
  try {
    final p = await c.projector().info();
    print('Projector: ${p.power.name} ${p.summary}');
  } catch (e) {
    print('Projector: $e');
  }
  exit(0);
}
