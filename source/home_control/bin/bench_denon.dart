// ignore_for_file: avoid_print
// Latency check against the real Denon: how long a status read takes, and how long from sending a
// volume command until the AVR's echo comes back. Volume is only ever re-sent at the value the AVR
// already has (no audible change).
import 'dart:async';

import 'package:home_control/drivers/denon.dart';

Future<void> main() async {
  final d = DenonAvr('192.168.1.3');
  Future<int> ms(Future<Object?> Function() f) async {
    final t = Stopwatch()..start();
    await f();
    return t.elapsedMilliseconds;
  }

  DenonState? s;
  final q1 = await ms(() async => s = await d.tryQuery());
  print('status read #1 (connect included): $q1 ms -> $s');
  if (s == null || s!.power == null) {
    print('Denon does not answer (plug off?)');
    return;
  }
  for (var i = 2; i <= 4; i++) {
    print('status read #$i: ${await ms(() => d.query())} ms');
  }
  if (s!.isOn && s!.volume != null) {
    final v = s!.volume!;
    final echoes = <int>[];
    final sw = Stopwatch();
    Completer<void>? waiting;
    final sub = d.lines.listen((l) {
      if (l.startsWith('MV') && !l.startsWith('MVMAX') && waiting != null && !waiting!.isCompleted) {
        echoes.add(sw.elapsedMilliseconds);
        waiting!.complete();
      }
    });
    for (var i = 1; i <= 8; i++) {
      waiting = Completer<void>();
      sw
        ..reset()
        ..start();
      await d.setVolume(i.isOdd ? v - 0.5 : v); // a real 0.5 dB change each time, back to the start level at the end
      final wrote = sw.elapsedMilliseconds;
      await waiting!.future.timeout(const Duration(seconds: 2), onTimeout: () => echoes.add(-1));
      print('volume #$i: left the phone after $wrote ms, AVR echo after ${echoes.last} ms');
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    final t = Stopwatch()..start();
    for (var i = 0; i < 10; i++) {
      await d.setVolume(i.isOdd ? v - 0.5 : v);
    }
    await d.setVolume(v);
    print('10 volume writes in a row: ${t.elapsedMilliseconds} ms');
    await sub.cancel();
    print('volume after: ${(await d.query()).volume} (was $v)');
  } else {
    print('Denon is in standby: volume is not accepted, only reads measured');
  }
  d.disconnect();
}
