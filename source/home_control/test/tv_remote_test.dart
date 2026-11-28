import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_control/config/tv_identity.dart';
import 'package:home_control/drivers/tv_remote.dart';

/// A pretend Mi box: speaks the same protocol over TLS using the app's own certificate, so the
/// framing, the handshake and the pairing proof are exercised end to end.
Future<(SecureServerSocket, Stream<List<int>> Function())> _fakeTv(
  int port,
  void Function(SecureSocket) onClient,
) async {
  final ctx = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificatesBytes(utf8.encode(kTvCertPem))
    ..useCertificateChainBytes(utf8.encode(kTvCertPem))
    ..usePrivateKeyBytes(utf8.encode(kTvKeyPem));
  final server = await SecureServerSocket.bind(
    InternetAddress.loopbackIPv4,
    port,
    ctx,
    requestClientCertificate: true,
  );
  server.listen(onClient);
  return (server, () => const Stream<List<int>>.empty());
}

class _Reader {
  _Reader(Stream<List<int>> s) {
    s.listen((d) {
      _buf.addAll(d);
      _c?.complete();
    });
  }
  final List<int> _buf = [];
  Completer<void>? _c;

  Future<Map<int, List<Object>>> next() async {
    while (true) {
      var len = 0, shift = 0, i = 0;
      var have = false;
      while (i < _buf.length) {
        final b = _buf[i++];
        len |= (b & 0x7F) << shift;
        if (b & 0x80 == 0) {
          have = true;
          break;
        }
        shift += 7;
      }
      if (have && _buf.length >= i + len) {
        final m = _buf.sublist(i, i + len);
        _buf.removeRange(0, i + len);
        return pbParse(m);
      }
      _c = Completer<void>();
      await _c!.future.timeout(const Duration(seconds: 5));
    }
  }
}

void main() {
  main6();
  main5();
  main4();
  main3();
  main2();
  test('the certificate parser reads the modulus and exponent that openssl reports', () {
    final pem = File('test/tv_cert.pem').readAsStringSync();
    final (n, e) = rsaPublicNumbers(pemToDer(pem));
    expect(
      n
          .toRadixString(16)
          .toUpperCase()
          .startsWith('C49720641B7C0FA1A804555DE0FCE948E6B01B04'),
      isTrue,
    );
    expect(e, BigInt.from(65537));
    expect(
      pemToDer(kTvCertPem),
      pemToDer(pem),
      reason: 'the app and the test use the same certificate',
    );
  });

  test('protobuf helpers round-trip', () {
    final msg = [
      ...pbVarint(1, 2),
      ...pbVarint(2, 200),
      ...pbBytes(10, [...pbString(1, 'abc'), ...pbVarint(2, 300)]),
    ];
    final m = pbParse(msg);
    expect(m[1], [2]);
    expect(m[2], [200]);
    final inner = pbParse(m[10]!.first as List<int>);
    expect(utf8.decode(inner[1]!.first as List<int>), 'abc');
    expect(inner[2], [300]);
  });

  test('pairing secret is 32 bytes and depends on the code', () {
    final der = pemToDer(kTvCertPem);
    final a = pairingSecret(der, der, 'A1B2C3');
    final b = pairingSecret(der, der, 'A1B2C4');
    expect(a.length, 32);
    expect(a, isNot(b));
  });

  test('pairing against a pretend TV: right code is accepted, wrong code is refused', () async {
    final der = pemToDer(kTvCertPem);
    // Find a code whose first byte matches the secret's first byte, as a real TV would show.
    String code = '';
    for (var i = 0; i < 0x10000; i++) {
      final tail = i.toRadixString(16).padLeft(4, '0').toUpperCase();
      final s = pairingSecret(der, der, '00$tail');
      code = '${s[0].toRadixString(16).padLeft(2, '0').toUpperCase()}$tail';
      if (pairingSecret(der, der, code)[0] == s[0]) break;
    }
    var accepted = false;
    final (server, _) = await _fakeTv(16467, (sock) async {
      final r = _Reader(sock);
      Future<void> reply(int field, [List<int> body = const []]) async =>
          sock.add(
            pbFrame([
              ...pbVarint(1, 2),
              ...pbVarint(2, 200),
              ...pbBytes(field, body),
            ]),
          );
      try {
        await r.next();
        await reply(11);
        await r.next();
        await reply(20, [
          ...pbBytes(1, [...pbVarint(1, 3), ...pbVarint(2, 6)]),
          ...pbVarint(3, 1),
        ]);
        await r.next();
        await reply(31);
        final secret =
            (pbParse((await r.next())[40]!.first as List<int>)[1]!.first
                as List<int>);
        final expected = pairingSecret(der, der, code);
        accepted = const ListEquality().equals(secret, expected);
        if (accepted) await reply(41);
        await sock.close();
      } catch (_) {}
    });
    final p = await TvPairing.start('127.0.0.1', port: 16467);
    await expectLater(
      p.finish('FFFFFF'),
      throwsA(isA<TvException>()),
      reason: 'a wrong code never reaches the TV',
    );
    await p.close();
    final p2 = await TvPairing.start('127.0.0.1', port: 16467);
    await p2.finish(code);
    expect(accepted, isTrue);
    await server.close();
  });

  test(
    'remote link: handshake, ping reply and a key press against a pretend TV',
    () async {
      final got = <String>[];
      final done = Completer<void>();
      final (server, _) = await _fakeTv(16466, (sock) async {
        final r = _Reader(sock);
        try {
          sock.add(pbFrame(pbBytes(1, pbVarint(1, 1))));
          final cfg = await r.next();
          got.add('config:${cfg[1] != null}');
          sock.add(pbFrame(pbBytes(2, pbVarint(1, 1))));
          final active = await r.next();
          got.add('active:${active[2] != null}');
          sock.add(pbFrame(pbBytes(8, pbVarint(1, 77))));
          // the key press and the ping reply can arrive in either order
          for (var n = 0; n < 2; n++) {
            final m = await r.next();
            if (m[9] != null)
              got.add('pong:${pbParse(m[9]!.first as List<int>)[1]}');
            if (m[10] != null) {
              final key = pbParse(m[10]!.first as List<int>);
              got.add('key:${key[1]!.first}/${key[2]!.first}');
            }
          }
          done.complete();
        } catch (e) {
          if (!done.isCompleted) done.completeError(e);
        }
      });
      final tv = TvRemote('127.0.0.1', port: 16466);
      await tv.sendKey(TvKey.home);
      await done.future.timeout(const Duration(seconds: 8));
      await tv.close();
      await server.close();
      expect(got.take(2), ['config:true', 'active:true']);
      expect(got.skip(2).toSet(), {'pong:[77]', 'key:3/3'});
    },
  );
}

class ListEquality {
  const ListEquality();
  bool equals(List<int> a, List<int> b) =>
      a.length == b.length &&
      Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);
}

void main2() {
  test(
    'five quick key presses open exactly one connection to the TV',
    () async {
      var connections = 0;
      final done = Completer<void>();
      final keys = <int>[];
      final (server, _) = await _fakeTv(16477, (sock) async {
        connections++;
        final r = _Reader(sock);
        try {
          sock.add(pbFrame(pbBytes(1, pbVarint(1, 1))));
          await r.next();
          sock.add(pbFrame(pbBytes(2, pbVarint(1, 1))));
          await r.next();
          while (keys.length < 5) {
            final m = await r.next();
            if (m[10] != null)
              keys.add(pbParse(m[10]!.first as List<int>)[1]!.first as int);
          }
          done.complete();
        } catch (e) {
          if (!done.isCompleted) done.completeError(e);
        }
      });
      final tv = TvRemote('127.0.0.1', port: 16477);
      await Future.wait([for (var i = 0; i < 5; i++) tv.sendKey(TvKey.home)]);
      await done.future.timeout(const Duration(seconds: 8));
      await tv.close();
      await server.close();
      expect(connections, 1);
      expect(keys, List.filled(5, TvKey.home));
    },
  );
}

/// The smart power button against a pretend box that says it is asleep, on, or says nothing.
void main3() {
  Future<(String, int)> powerAgainst(int port, bool? started) async {
    final key = Completer<int>();
    final (server, _) = await _fakeTv(port, (sock) async {
      final r = _Reader(sock);
      try {
        sock.add(pbFrame(pbBytes(1, pbVarint(1, 1))));
        await r.next();
        sock.add(pbFrame(pbBytes(2, pbVarint(1, 1))));
        await r.next();
        if (started != null)
          sock.add(pbFrame(pbBytes(40, pbVarint(1, started ? 1 : 0))));
        while (!key.isCompleted) {
          final m = await r.next();
          if (m[10] != null)
            key.complete(pbParse(m[10]!.first as List<int>)[1]!.first as int);
        }
      } catch (e) {
        if (!key.isCompleted) key.completeError(e);
      }
    });
    final tv = TvRemote('127.0.0.1', port: port);
    final did = await tv.power();
    final code = await key.future.timeout(const Duration(seconds: 8));
    await tv.close();
    await server.close();
    return (did, code);
  }

  test('power: box says it is asleep -> wake-only key (224)', () async {
    expect(await powerAgainst(16488, false), ('wake', TvKey.wakeup));
  });

  test('power: box says it is on -> power key puts it to sleep', () async {
    expect(await powerAgainst(16489, true), ('sleep', TvKey.power));
  });

  test('power: box says nothing -> power key, reported as a toggle', () async {
    expect(await powerAgainst(16490, null), ('toggle', TvKey.power));
  });
}

void main4() {
  test('power: a box that does not answer gives a clear message, not a raw socket error', () async {
    final tv = TvRemote('127.0.0.1', port: 16499); // nothing listens here
    await expectLater(
      tv.power(),
      throwsA(
        isA<TvException>().having(
          (e) => e.message,
          'message',
          contains('deep sleep'),
        ),
      ),
    );
  });
}

void main5() {
  test(
    'power: box is on and the sleep is not confirmed -> no key is sent',
    () async {
      final keys = <int>[];
      final (server, _) = await _fakeTv(16491, (sock) async {
        final r = _Reader(sock);
        try {
          sock.add(pbFrame(pbBytes(1, pbVarint(1, 1))));
          await r.next();
          sock.add(pbFrame(pbBytes(2, pbVarint(1, 1))));
          await r.next();
          sock.add(pbFrame(pbBytes(40, pbVarint(1, 1))));
          while (true) {
            final m = await r.next();
            if (m[10] != null)
              keys.add(pbParse(m[10]!.first as List<int>)[1]!.first as int);
          }
        } catch (_) {}
      });
      final tv = TvRemote('127.0.0.1', port: 16491);
      final did = await tv.power(confirmSleep: () async => false);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await tv.close();
      await server.close();
      expect(did, 'cancelled');
      expect(keys, isEmpty);
    },
  );

  test(
    'power: a sleeping box is woken WITHOUT asking for confirmation',
    () async {
      var asked = false;
      final key = Completer<int>();
      final (server, _) = await _fakeTv(16492, (sock) async {
        final r = _Reader(sock);
        try {
          sock.add(pbFrame(pbBytes(1, pbVarint(1, 1))));
          await r.next();
          sock.add(pbFrame(pbBytes(2, pbVarint(1, 1))));
          await r.next();
          sock.add(pbFrame(pbBytes(40, pbVarint(1, 0))));
          while (!key.isCompleted) {
            final m = await r.next();
            if (m[10] != null)
              key.complete(pbParse(m[10]!.first as List<int>)[1]!.first as int);
          }
        } catch (_) {}
      });
      final tv = TvRemote('127.0.0.1', port: 16492);
      final did = await tv.power(
        confirmSleep: () async {
          asked = true;
          return true;
        },
      );
      final code = await key.future.timeout(const Duration(seconds: 6));
      await tv.close();
      await server.close();
      expect(did, 'wake');
      expect(code, TvKey.wakeup);
      expect(asked, isFalse);
    },
  );
}

void main6() {
  /// Runs [action] against a pretend box that reports [started] (null = says nothing) and returns what the
  /// action answered plus every key code the box received.
  Future<(String, List<int>)> against(
    int port,
    bool? started,
    Future<String> Function(TvRemote) action,
  ) async {
    final keys = <int>[];
    final (server, _) = await _fakeTv(port, (sock) async {
      final r = _Reader(sock);
      try {
        sock.add(pbFrame(pbBytes(1, pbVarint(1, 1))));
        await r.next();
        sock.add(pbFrame(pbBytes(2, pbVarint(1, 1))));
        await r.next();
        if (started != null)
          sock.add(pbFrame(pbBytes(40, pbVarint(1, started ? 1 : 0))));
        while (true) {
          final m = await r.next();
          if (m[10] != null)
            keys.add(pbParse(m[10]!.first as List<int>)[1]!.first as int);
        }
      } catch (_) {}
    });
    final tv = TvRemote('127.0.0.1', port: port);
    final answer = await action(tv);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await tv.close();
    await server.close();
    return (answer, keys);
  }

  Future<void> check(
    int port,
    bool? started,
    Future<String> Function(TvRemote) action,
    String wantAnswer,
    List<int> wantKeys,
  ) async {
    final (answer, keys) = await against(port, started, action);
    expect(answer, wantAnswer);
    expect(keys, wantKeys);
  }

  test('sleepIfOn: box on -> power key; asleep -> nothing; silent -> nothing (never toggles blindly)', () async {
    await check(16501, true, (t) => t.sleepIfOn(), 'sleep', [TvKey.power]);
    await check(16502, false, (t) => t.sleepIfOn(), 'already asleep', []);
    await check(16503, null, (t) => t.sleepIfOn(), 'unknown', []);
  });

  test('wakeIfAsleep: asleep or silent -> wake key; on -> nothing', () async {
    await check(16504, false, (t) => t.wakeIfAsleep(), 'wake', [TvKey.wakeup]);
    await check(16505, true, (t) => t.wakeIfAsleep(), 'already on', []);
    await check(16506, null, (t) => t.wakeIfAsleep(), 'wake', [TvKey.wakeup]);
  });
}
