/// Android TV remote protocol v2 (what the Google TV / Mi box remote app speaks), over TLS.
///
///  * Pairing on port 6467: the TV shows a 6 character code, the app proves it saw it.
///  * Remote on port 6466: key presses, with ping replies to keep the link alive.
///
/// Messages are protobuf, each prefixed by its length as a varint. Only the few fields needed are
/// written by hand here.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import '../config/tv_identity.dart';
import '../core/app_log.dart';

/// Android key codes the remote uses.
class TvKey {
  static const home = 3;
  static const back = 4;
  static const up = 19;
  static const down = 20;
  static const left = 21;
  static const right = 22;
  static const center = 23;
  static const power = 26;
  static const playPause = 85;
  static const wakeup =
      224; // wakes a sleeping box; unlike power it never puts it to sleep
  static const volumeUp = 24;
  static const volumeDown = 25;
  static const mute = 164;
}

// ------------------------------------------------------------------ protobuf
List<int> _varint(int v) {
  final out = <int>[];
  var n = v;
  while (n > 0x7F) {
    out.add((n & 0x7F) | 0x80);
    n >>= 7;
  }
  out.add(n);
  return out;
}

List<int> pbVarint(int field, int value) => [
  ..._varint(field << 3),
  ..._varint(value),
];
List<int> pbBytes(int field, List<int> value) => [
  ..._varint((field << 3) | 2),
  ..._varint(value.length),
  ...value,
];
List<int> pbString(int field, String value) =>
    pbBytes(field, utf8.encode(value));

/// Adds the length prefix a message needs on the wire.
List<int> pbFrame(List<int> message) => [
  ..._varint(message.length),
  ...message,
];

/// Reads a message into field number -> values (int for varints, List<int> for byte fields).
Map<int, List<Object>> pbParse(List<int> data) {
  final out = <int, List<Object>>{};
  var i = 0;
  (int, int) readVarint() {
    var result = 0;
    var shift = 0;
    while (i < data.length) {
      final b = data[i++];
      result |= (b & 0x7F) << shift;
      if (b & 0x80 == 0) break;
      shift += 7;
    }
    return (result, i);
  }

  while (i < data.length) {
    final (tag, _) = readVarint();
    final field = tag >> 3;
    final wire = tag & 7;
    if (wire == 0) {
      final (v, _) = readVarint();
      out.putIfAbsent(field, () => []).add(v);
    } else if (wire == 2) {
      final (len, _) = readVarint();
      out.putIfAbsent(field, () => []).add(data.sublist(i, i + len));
      i += len;
    } else if (wire == 5) {
      i += 4;
    } else if (wire == 1) {
      i += 8;
    } else {
      break;
    }
  }
  return out;
}

// ------------------------------------------------------------------ certificates
/// Reads the RSA modulus and exponent out of a DER certificate (needed for the pairing secret).
(BigInt, BigInt) rsaPublicNumbers(Uint8List der) {
  // Tiny DER reader: returns (tag, valueStart, valueEnd) at [pos].
  (int, int, int) tlv(Uint8List b, int pos) {
    final tag = b[pos];
    var len = b[pos + 1];
    var start = pos + 2;
    if (len & 0x80 != 0) {
      final n = len & 0x7F;
      len = 0;
      for (var k = 0; k < n; k++) {
        len = (len << 8) | b[start + k];
      }
      start += n;
    }
    return (tag, start, start + len);
  }

  BigInt big(Uint8List b, int s, int e) {
    var v = BigInt.zero;
    for (var k = s; k < e; k++) {
      v = (v << 8) | BigInt.from(b[k]);
    }
    return v;
  }

  final (_, certStart, _) = tlv(der, 0);
  final (_, tbsStart, tbsEnd) = tlv(der, certStart);
  // tbsCertificate fields: [0] version (optional, tag 0xA0), serial, signature, issuer, validity, subject, spki
  var pos = tbsStart;
  var index = 0;
  var spkiIndex = 5;
  while (pos < tbsEnd) {
    final (tag, s, e) = tlv(der, pos);
    if (index == 0 && tag == 0xA0) spkiIndex = 6;
    if (index == spkiIndex) {
      final (_, spkiBody, spkiEnd) = tlv(der, pos);
      // spki: algorithm SEQUENCE, then BIT STRING
      final (_, _, algEnd) = tlv(der, spkiBody);
      final (bitTag, bitStart, bitEnd) = tlv(der, algEnd);
      assert(bitTag == 0x03 && bitEnd <= spkiEnd);
      // skip the "unused bits" byte, then it is SEQUENCE { INTEGER n, INTEGER e }
      final (_, seqStart, _) = tlv(der, bitStart + 1);
      final (_, nStart, nEnd) = tlv(der, seqStart);
      final (_, eStart, eEnd) = tlv(der, nEnd);
      return (big(der, nStart, nEnd), big(der, eStart, eEnd));
    }
    pos = e;
    index++;
    if (s < 0) break;
  }
  throw const FormatException(
    'Could not read the public key from the certificate',
  );
}

Uint8List pemToDer(String pem) {
  final body = pem
      .split('\n')
      .map((l) => l.trim())
      .where((l) => !l.startsWith('-----') && l.isNotEmpty)
      .join();
  return Uint8List.fromList(base64.decode(body));
}

List<int> _bigBytes(BigInt v) {
  var hex = v.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  return [
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}

/// The pairing proof: SHA-256 over both public keys and the last 4 characters of the code.
/// The first byte of the result must equal the first two characters of the code.
List<int> pairingSecret(
  Uint8List clientCertDer,
  Uint8List serverCertDer,
  String code,
) {
  final (cn, ce) = rsaPublicNumbers(clientCertDer);
  final (sn, se) = rsaPublicNumbers(serverCertDer);
  final tail = code.substring(2);
  final digest = crypto.sha256.convert([
    ..._bigBytes(cn),
    ..._bigBytes(ce),
    ..._bigBytes(sn),
    ..._bigBytes(se),
    for (var i = 0; i < tail.length; i += 2)
      int.parse(tail.substring(i, i + 2), radix: 16),
  ]);
  return digest.bytes;
}

// ------------------------------------------------------------------ connection
SecurityContext _context() => SecurityContext(withTrustedRoots: false)
  ..useCertificateChainBytes(utf8.encode(kTvCertPem))
  ..usePrivateKeyBytes(utf8.encode(kTvKeyPem));

/// Reads length-prefixed frames from a socket.
class _Frames {
  _Frames(Stream<List<int>> s) {
    _sub = s.listen(
      (d) {
        _buf.addAll(d);
        _wake();
      },
      onDone: () {
        closed = true;
        _wake();
      },
      onError: (_) {
        closed = true;
        _wake();
      },
    );
  }

  late final StreamSubscription<List<int>> _sub;
  final List<int> _buf = [];
  Completer<void>? _w;
  bool closed = false;

  void _wake() {
    final w = _w;
    _w = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  List<int>? _tryTake() {
    var len = 0;
    var shift = 0;
    var i = 0;
    while (true) {
      if (i >= _buf.length) return null;
      final b = _buf[i++];
      len |= (b & 0x7F) << shift;
      if (b & 0x80 == 0) break;
      shift += 7;
    }
    if (_buf.length < i + len) return null;
    final msg = _buf.sublist(i, i + len);
    _buf.removeRange(0, i + len);
    return msg;
  }

  Future<List<int>> next({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final end = DateTime.now().add(timeout);
    while (true) {
      final m = _tryTake();
      if (m != null) return m;
      if (closed) throw const SocketException('The TV closed the connection');
      final left = end.difference(DateTime.now());
      if (left.isNegative) throw TimeoutException('The TV did not answer');
      _w = Completer<void>();
      await _w!.future.timeout(left, onTimeout: () {});
    }
  }

  Future<void> cancel() => _sub.cancel();
}

class TvException implements Exception {
  TvException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A pairing in progress: the TV is showing the code, [finish] sends it back.
class TvPairing {
  TvPairing._(this._socket, this._frames);
  final SecureSocket _socket;
  final _Frames _frames;

  static Future<TvPairing> start(String host, {int port = 6467}) async {
    AppLog.I.add('tv', 'pairing: connecting to $host:$port');
    final socket = await SecureSocket.connect(
      host,
      port,
      context: _context(),
      onBadCertificate: (_) => true,
      timeout: const Duration(seconds: 6),
    );
    final frames = _Frames(socket);
    void send(List<int> m) => socket.add(pbFrame(m));
    List<int> outer(int field, List<int> body) => [
      ...pbVarint(1, 2),
      ...pbVarint(2, 200),
      ...pbBytes(field, body),
    ];
    final encoding = [
      ...pbVarint(1, 3),
      ...pbVarint(2, 6),
    ]; // hexadecimal, 6 symbols

    try {
      send(
        outer(10, [
          ...pbString(1, 'androidtvremote'),
          ...pbString(2, 'Home Control'),
        ]),
      );
      var m = pbParse(await frames.next());
      if (m[11] == null)
        throw TvException('The TV did not accept the pairing request');
      send(outer(20, [...pbBytes(1, encoding), ...pbVarint(3, 1)]));
      m = pbParse(await frames.next());
      if (m[20] == null) throw TvException('The TV did not answer the options');
      send(outer(30, [...pbBytes(1, encoding), ...pbVarint(2, 1)]));
      m = pbParse(await frames.next());
      if (m[31] == null)
        throw TvException('The TV did not confirm the configuration');
      AppLog.I.add('tv', 'pairing: the TV should now show a code');
      return TvPairing._(socket, frames);
    } catch (_) {
      await frames.cancel();
      socket.destroy();
      rethrow;
    }
  }

  /// Sends the proof for [code]. Throws [TvException] if the code is wrong.
  Future<void> finish(String code) async {
    final c = code.trim().toUpperCase();
    if (!RegExp(r'^[0-9A-F]{6}$').hasMatch(c))
      throw TvException('The code is 6 characters, 0 to 9 and A to F');
    final server = _socket.peerCertificate;
    if (server == null) throw TvException('The TV sent no certificate');
    final secret = pairingSecret(pemToDer(kTvCertPem), server.der, c);
    if (secret[0] != int.parse(c.substring(0, 2), radix: 16))
      throw TvException('That code does not match what the TV expects');
    _socket.add(
      pbFrame([
        ...pbVarint(1, 2),
        ...pbVarint(2, 200),
        ...pbBytes(40, pbBytes(1, secret)),
      ]),
    );
    final m = pbParse(await _frames.next());
    await close();
    if (m[41] == null) throw TvException('The TV refused the code');
    AppLog.I.add('tv', 'pairing: done');
  }

  Future<void> close() async {
    await _frames.cancel();
    _socket.destroy();
  }
}

/// The remote link: connects on demand, answers pings, sends keys.
class TvRemote {
  TvRemote(this.host, {this.port = 6466});
  String host;
  final int port;

  SecureSocket? _socket;
  _Frames? _frames;

  /// null until the box says; then true (on) or false (asleep).
  bool? isOn;
  Completer<void>? _ready;
  Timer? _idle;

  Future<void>? _connecting;

  /// Several quick key presses share one connection attempt instead of each opening their own.
  Future<void> _connect() {
    if (_socket != null && !(_frames?.closed ?? true))
      return Future<void>.value();
    return _connecting ??= _open().whenComplete(() => _connecting = null);
  }

  Future<void> _open() async {
    AppLog.I.add('tv', 'connecting to $host:$port');
    isOn = null;
    final socket = await SecureSocket.connect(
      host,
      port,
      context: _context(),
      onBadCertificate: (_) => true,
      timeout: const Duration(seconds: 6),
    );
    final frames = _Frames(socket);
    _socket = socket;
    _frames = frames;
    final ready = _ready = Completer<void>();
    unawaited(_listen(socket, frames, ready));
    await ready.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => throw TvException(
        'The TV did not finish the handshake. Pair again from the TV tab.',
      ),
    );
  }

  Future<void> _listen(
    SecureSocket socket,
    _Frames frames,
    Completer<void> ready,
  ) async {
    try {
      while (true) {
        final m = pbParse(
          await frames.next(timeout: const Duration(minutes: 5)),
        );
        if (m[1] != null) {
          // The TV announces itself; we answer with our own configuration.
          final device = [
            ...pbString(1, 'Home Control'),
            ...pbString(2, 'Home'),
            ...pbVarint(3, 1),
            ...pbString(4, '1'),
            ...pbString(5, 'androidtv-remote'),
            ...pbString(6, '1.0.0'),
          ];
          socket.add(
            pbFrame(pbBytes(1, [...pbVarint(1, 622), ...pbBytes(2, device)])),
          );
        } else if (m[2] != null) {
          socket.add(pbFrame(pbBytes(2, pbVarint(1, 622))));
          if (!ready.isCompleted) ready.complete();
        } else if (m[40] != null) {
          // The box says whether it is on: RemoteStart { started }.
          isOn =
              ((pbParse(m[40]!.first as List<int>)[1]?.first as int?) ?? 0) ==
              1;
          AppLog.I.add(
            'tv',
            'the box reports it is ${isOn == true ? 'on' : 'asleep'}',
          );
        } else if (m[8] != null) {
          final ping = pbParse(m[8]!.first as List<int>);
          final val = (ping[1]?.first as int?) ?? 0;
          socket.add(pbFrame(pbBytes(9, pbVarint(1, val))));
        }
      }
    } catch (e) {
      if (!ready.isCompleted) ready.completeError(TvException('$e'));
      AppLog.I.add('tv', 'link closed: ${e.toString().split('\n').first}');
      socket.destroy();
      if (identical(_socket, socket)) _socket = null;
    }
  }

  Future<void> _sendChain = Future<void>.value();

  /// One short key press. Connects first if needed. Presses are queued, so fast taps go out in
  /// order instead of colliding on the socket.
  Future<void> sendKey(int keyCode) {
    final r = _sendChain.catchError((_) {}).then((_) => _sendKeyNow(keyCode));
    _sendChain = r;
    return r;
  }

  Future<void> _sendKeyNow(int keyCode) async {
    await _connect();
    // direction 3 = short press
    _socket!.add(
      pbFrame(pbBytes(10, [...pbVarint(1, keyCode), ...pbVarint(2, 3)])),
    );
    await _socket!.flush();
    _idle?.cancel();
    _idle = Timer(const Duration(minutes: 2), close);
  }

  /// The one power button. When the box reports it is asleep it sends the wake-only key; when it is on
  /// it sends the power key (which puts it to sleep); if the box does not say, it sends the power key.
  Future<String> power({Future<bool> Function()? confirmSleep}) async {
    try {
      await _connect();
    } catch (e) {
      AppLog.I.add(
        'tv',
        'power: cannot reach the box: ${e.toString().split('\n').first}',
      );
      throw TvException(
        'The box does not answer. In deep sleep its Wi-Fi is off, so no key can reach it over Wi-Fi: wake it with its own remote.',
      );
    }
    for (var i = 0; i < 15 && isOn == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (isOn == false) {
      await sendKey(TvKey.wakeup);
      AppLog.I.add('tv', 'power: the box was asleep, sent the wake key');
      return 'wake';
    }
    if (isOn == true && confirmSleep != null && !await confirmSleep()) {
      AppLog.I.add('tv', 'power: sleep not confirmed, nothing sent');
      return 'cancelled';
    }
    await sendKey(TvKey.power);
    AppLog.I.add(
      'tv',
      'power: sent the power key (${isOn == null ? 'state unknown' : 'box was on'})',
    );
    return isOn == null ? 'toggle' : 'sleep';
  }

  /// For Shutdown: puts the box to sleep only if it says it is on. Never toggles blindly.
  /// Returns 'sleep', 'already asleep' or 'unknown' (the box did not say, so nothing was sent).
  Future<String> sleepIfOn() async {
    await _connect();
    for (var i = 0; i < 15 && isOn == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (isOn == true) {
      await sendKey(TvKey.power);
      AppLog.I.add(
        'tv',
        'shutdown: the box was on, sent the power key (sleep)',
      );
      return 'sleep';
    }
    return isOn == false ? 'already asleep' : 'unknown';
  }

  /// For Wake: sends the wake-only key unless the box says it is already on.
  /// Returns 'wake' or 'already on'.
  Future<String> wakeIfAsleep() async {
    await _connect();
    for (var i = 0; i < 15 && isOn == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (isOn == true) return 'already on';
    await sendKey(TvKey.wakeup);
    AppLog.I.add('tv', 'wake: sent the wake key');
    return 'wake';
  }

  Future<void> close() async {
    _idle?.cancel();
    final s = _socket;
    _socket = null;
    s?.destroy();
  }
}
