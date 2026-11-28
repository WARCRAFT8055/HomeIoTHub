import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_control/drivers/denon.dart';

/// A pretend Denon on localhost: answers like the real telnet interface, echoes volume changes,
/// and records what it was sent and how many connections were opened.
class PretendDenon {
  PretendDenon._(this.server);
  final ServerSocket server;
  final received = <String>[];
  int connections = 0;
  double volume = 60;
  final _sockets = <Socket>[];
  int get port => server.port;

  static Future<PretendDenon> start() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final d = PretendDenon._(s);
    s.listen(d._onClient);
    return d;
  }

  String _mv(double v) {
    final whole = v.truncate().toString().padLeft(2, '0');
    return 'MV$whole${(v - v.truncate()) >= 0.5 ? '5' : ''}';
  }

  void _onClient(Socket c) {
    connections++;
    _sockets.add(c);
    var buf = '';
    c.cast<List<int>>().transform(latin1.decoder).listen((chunk) {
      buf += chunk;
      final parts = buf.split('\r');
      buf = parts.removeLast();
      for (final cmd in parts) {
        received.add(cmd);
        void say(String s) => c.add(latin1.encode('$s\r'));
        switch (cmd) {
          case 'PW?':
            say('PWON');
          case 'MV?':
            say(_mv(volume));
            say('MVMAX 75');
          case 'SI?':
            say('SISAT/CBL');
          case 'MU?':
            say('MUOFF');
          case 'MS?':
            say('MSAUTO');
          case 'Z2?':
            say('Z2OFF');
          case 'ECO?':
            say('ECOON');
          case 'MVUP':
            volume += 0.5;
            say(_mv(volume));
          case 'MVDOWN':
            volume -= 0.5;
            say(_mv(volume));
          default:
            if (cmd.startsWith('MV') && !cmd.startsWith('MVMAX')) {
              final d = cmd.substring(2);
              volume = d.length >= 3 ? int.parse(d) / 10 : double.parse(d);
              say(_mv(volume));
            }
        }
      }
    }, onDone: () => _sockets.remove(c));
  }

  /// Drops every client, as the AVR does when it closes an idle connection.
  void dropClients() {
    for (final s in List.of(_sockets)) {
      s.destroy();
    }
    _sockets.clear();
  }

  Future<void> stop() async {
    dropClients();
    await server.close();
  }
}

void main() {
  late PretendDenon avr;
  late DenonAvr d;

  setUp(() async {
    avr = await PretendDenon.start();
    d = DenonAvr('127.0.0.1', port: avr.port);
  });

  tearDown(() async {
    d.disconnect();
    await avr.stop();
  });

  test('a volume write leaves the phone at once and does not wait for a reply', () async {
    await d.setVolume(55); // opens the connection
    final t = Stopwatch()..start();
    for (var i = 0; i < 10; i++) {
      await d.setVolume(50 + i * 0.5);
    }
    expect(t.elapsedMilliseconds, lessThan(150), reason: '10 writes in a row take milliseconds, not 9 seconds');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(avr.received.where((c) => c.startsWith('MV')).length, 11);
    expect(avr.received.last, 'MV545');
    expect(avr.connections, 1, reason: 'one connection is reused');
  });

  test('volume never goes above 0 dB (raw 80), whatever is asked', () async {
    await d.setVolumeDb(5);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(avr.received.last, 'MV80');
    await d.setVolumeDb(-100);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(avr.received.last, 'MV00');
    await d.setVolumeDb(-44.5);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(avr.received.last, 'MV355');
  });

  test('the AVR echo arrives on the lines stream, also for changes made elsewhere', () async {
    final got = <String>[];
    final sub = d.lines.listen(got.add);
    await d.volumeUp();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(got, contains('MV605'));
    expect(DenonAvr.parseVolume('605'), 60.5);
    await sub.cancel();
  });

  test('a status read is fast, complete and shares the connection', () async {
    final t = Stopwatch()..start();
    final s = await d.query();
    expect(t.elapsedMilliseconds, lessThan(1200), reason: 'it used to take 2.7 s');
    expect(s.power, 'ON');
    expect(s.volume, 60);
    expect(s.volumeMax, 75);
    expect(s.input, 'SAT/CBL');
    expect(s.mute, false);
    expect(s.eco, 'ON');
    await d.query();
    expect(avr.connections, 1);
  });

  test('a volume press is not held up by a status read in progress', () async {
    final read = d.query();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final t = Stopwatch()..start();
    await d.volumeUp();
    expect(t.elapsedMilliseconds, lessThan(60));
    await read;
    expect(avr.received, contains('MVUP'));
  });

  test('a connection the AVR closed is replaced without an error', () async {
    await d.setVolume(55);
    avr.dropClients();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await d.setVolume(56);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(avr.received.last, 'MV56');
    expect(avr.connections, 2);
  });

  test('state patches: an echo changes one value, a late reading keeps the old ones', () {
    final s = DenonState(power: 'ON', volume: 60, volumeMax: 75, input: 'TV', mute: false);
    final patched = s.copyWith(volume: 61.5);
    expect(patched.volume, 61.5);
    expect(patched.input, 'TV');
    final late = DenonState(power: 'ON').fillFrom(s);
    expect(late.volume, 60);
    expect(late.input, 'TV');
  });
}
