/// Client for the small helper that runs on the PC (see pc-agent/HomeAgent.ps1).
/// One line in (`<token> <COMMAND>`), one line out (`OK key=value ...` or `ERR reason`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class PcAgentStatus {
  PcAgentStatus(this.fields);
  final Map<String, String> fields;

  /// True while the Windows sign-in / lock screen is showing.
  bool get locked => fields['locked'] == '1';
  String get user => fields['user'] ?? '';
}

class PcAgent {
  PcAgent(this.host, this.token, {this.port = 8765});

  final String host;
  final String token;
  final int port;

  Future<String?> _ask(
    String command, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    Socket? s;
    try {
      s = await Socket.connect(host, port, timeout: timeout);
      s.add(utf8.encode('$token $command\n'));
      await s.flush();
      final line = await s
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(timeout);
      return line;
    } catch (_) {
      return null;
    } finally {
      s?.destroy();
    }
  }

  static Map<String, String> _parse(String line) {
    final out = <String, String>{};
    for (final part in line.split(' ').skip(1)) {
      final i = part.indexOf('=');
      if (i > 0) out[part.substring(0, i)] = part.substring(i + 1);
    }
    return out;
  }

  /// null when the agent does not answer (PC off, agent not installed, or wrong token).
  Future<PcAgentStatus?> status() async {
    final r = await _ask('STATUS');
    if (r == null || !r.startsWith('OK')) return null;
    return PcAgentStatus(_parse(r));
  }

  /// Asks the PC to shut down in a few seconds. True only when the agent accepted it.
  Future<bool> shutdown() async {
    final r = await _ask('SHUTDOWN');
    return r != null && r.startsWith('OK');
  }
}
