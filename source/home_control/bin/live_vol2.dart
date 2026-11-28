// ignore_for_file: avoid_print
import 'dart:io';

import 'package:home_control/config/devices.dart';

Future<void> main() async {
  final s = await HomeConfig().denon().tryQuery();
  print(s == null ? 'Denon: no answer' : 'Denon power=${s.power} volume=${s.volumeDb} dB mute=${s.mute} input=${s.input}');
  exit(0);
}
