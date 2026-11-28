// ignore_for_file: avoid_print
import 'dart:io';

import 'package:home_control/config/agent_token.dart';
import 'package:home_control/drivers/pc_agent.dart';

Future<void> main() async {
  final good = PcAgent('127.0.0.1', kPcAgentToken, port: 8766);
  final bad = PcAgent('127.0.0.1', 'wrong-token', port: 8766);
  final s = await good.status();
  print('status with right token: ${s == null ? 'NO ANSWER' : s.fields}  locked=${s?.locked}');
  print('status with wrong token: ${await bad.status() == null ? 'rejected (good)' : 'ACCEPTED (bad)'}');
  print('shutdown wrong token:    ${await bad.shutdown() ? 'ACCEPTED (bad)' : 'rejected (good)'}');
  print('shutdown right token (dry run, nothing happens): ${await good.shutdown()}');
  print('nothing listening on 8767: ${await PcAgent('127.0.0.1', kPcAgentToken, port: 8767).status() == null ? 'no answer (good)' : '??'}');
  exit(0);
}
