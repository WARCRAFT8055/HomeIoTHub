// ignore_for_file: avoid_print
import 'dart:io';

import 'package:home_control/config/devices.dart';

Future<void> main() async {
  final d = HomeConfig().denon();
  final s = await d.tryQuery();
  print(s == null ? 'Denon: no answer' : 'Denon power=${s.power} volume=${s.volumeDb} dB input=${s.input}');
  exit(0);
}
