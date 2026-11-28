// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';

Future<bool> open(String host, int port) async {
  try {
    final s = await Socket.connect(host, port, timeout: const Duration(milliseconds: 700));
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> main() async {
  final hits = <String>[];
  for (var start = 1; start < 255; start += 64) {
    await Future.wait([
      for (var i = start; i < start + 64 && i < 255; i++)
        () async {
          final host = '192.168.1.$i';
          final a = await open(host, 6466);
          final b = await open(host, 6467);
          if (a || b) hits.add('$host  6466=$a 6467=$b');
        }(),
    ]);
  }
  hits.sort();
  print(hits.isEmpty ? 'nothing listens on 6466/6467 on 192.168.1.x' : hits.join('\n'));
  exit(0);
}
