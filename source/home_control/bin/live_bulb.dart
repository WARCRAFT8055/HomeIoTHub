// ignore_for_file: avoid_print
import 'dart:io';

import 'package:home_control/config/devices.dart';

Future<void> main(List<String> args) async {
  final b = HomeConfig().bulb();
  print('bulb all DPs: ${await b.status()}');
  if (args.contains('colour')) {
    // red, then back to white at the same brightness
    final before = await b.status();
    await b.setDps({'21': 'colour', '24': '000003e803e8'});
    await Future<void>.delayed(const Duration(seconds: 2));
    print('after colour: ${await b.status()}');
    await b.setDps({'21': 'white', '22': before['22'], if (before['23'] != null) '23': before['23']});
    await Future<void>.delayed(const Duration(seconds: 1));
    print('restored: ${await b.status()}');
  }
  exit(0);
}
