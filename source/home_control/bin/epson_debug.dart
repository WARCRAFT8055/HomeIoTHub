// ignore_for_file: avoid_print
import 'package:home_control/drivers/epson.dart';

Future<void> main() async {
  final p = EpsonProjector('192.168.1.9');
  final f = await p.readStatusFields();
  print('fields: $f');
  print('error: ${p.lastError}');
}
