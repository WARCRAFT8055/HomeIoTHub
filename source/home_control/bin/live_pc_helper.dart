// ignore_for_file: avoid_print
import 'dart:io';

import 'package:home_control/config/devices.dart';
import 'package:home_control/config/agent_token.dart';
import 'package:home_control/drivers/pc_agent.dart';

/// Asks the PC helper for its STATUS (read-only; never sends SHUTDOWN).
Future<void> main() async {
  final c = HomeConfig();
  final s = await c.pcAgent().status();
  print(s == null ? 'PC helper: no answer at ${c.pcHost}:8765' : 'PC helper answers: ${s.fields}  locked=${s.locked}');
  final bad = await PcAgent(c.pcHost, 'wrong-token').status();
  print(bad == null ? 'wrong token is refused (good)' : 'wrong token ACCEPTED (bad)');
  exit(0);
}
