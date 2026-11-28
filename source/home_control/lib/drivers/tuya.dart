/// Tuya local protocol client (versions 3.3 and 3.5), pure Dart.
///
/// Opens a short-lived TCP connection per operation so the single local
/// connection slot of the device is not held while the app is idle.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';

class TuyaException implements Exception {
  TuyaException(this.message);
  final String message;
  @override
  String toString() => 'TuyaException: $message';
}

class TuyaConfig {
  const TuyaConfig({
    required this.id,
    required this.host,
    required this.localKey,
    required this.version,
    this.port = 6668,
  });
  final String id;
  final String host;
  final String localKey;
  final double version;
  final int port;
}

// ---- command ids ----
const int _cmdSessStart = 3;
const int _cmdSessResp = 4;
const int _cmdSessFinish = 5;
const int _cmdControl = 7;
const int _cmdDpQuery = 0x0a;
const int _cmdControlNew = 0x0d;
const int _cmdDpQueryNew = 0x10;

const int _prefix55aa = 0x000055AA;
const int _suffix55aa = 0x0000AA55;
const int _prefix6699 = 0x00006699;
const int _suffix6699 = 0x00009966;

// ---- crypto helpers ----
final _rng = Random.secure();

Uint8List _randomBytes(int n) =>
    Uint8List.fromList(List<int>.generate(n, (_) => _rng.nextInt(256)));

Uint8List _utf8(String s) => Uint8List.fromList(utf8.encode(s));

Uint8List _ecb(Uint8List key, Uint8List data, {required bool encrypt}) {
  final c = PaddedBlockCipherImpl(PKCS7Padding(), ECBBlockCipher(AESEngine()));
  c.init(
    encrypt,
    PaddedBlockCipherParameters<CipherParameters, CipherParameters>(
      KeyParameter(key),
      null,
    ),
  );
  return c.process(data);
}

/// Returns ciphertext || 16-byte tag.
Uint8List _gcmEncrypt(
  Uint8List key,
  Uint8List nonce,
  Uint8List plain,
  Uint8List aad,
) {
  final c = GCMBlockCipher(AESEngine());
  c.init(true, AEADParameters(KeyParameter(key), 128, nonce, aad));
  return c.process(plain);
}

/// Input is ciphertext || tag. Throws if the tag does not verify.
Uint8List _gcmDecrypt(
  Uint8List key,
  Uint8List nonce,
  Uint8List data,
  Uint8List aad,
) {
  final c = GCMBlockCipher(AESEngine());
  c.init(false, AEADParameters(KeyParameter(key), 128, nonce, aad));
  return c.process(data);
}

Uint8List _hmacSha256(Uint8List key, Uint8List data) =>
    Uint8List.fromList(crypto.Hmac(crypto.sha256, key).convert(data).bytes);

final List<int> _crcTable = () {
  final t = List<int>.filled(256, 0);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
    }
    t[i] = c;
  }
  return t;
}();

int _crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

class _Frame {
  _Frame(this.cmd, this.payload, this.retcode);
  final int cmd;
  final Uint8List payload; // decrypted for 6699, raw for 55AA
  final int retcode;
}

/// One connected (and, for 3.5, key-negotiated) conversation with a device.
class TuyaSession {
  TuyaSession._(this._cfg, this._socket) {
    _realKey = _utf8(_cfg.localKey);
    _key = _realKey;
    _sub = _socket.listen(
      (d) {
        _buf.add(d);
        _wake();
      },
      onDone: () {
        _closed = true;
        _wake();
      },
      onError: (_) {
        _closed = true;
        _wake();
      },
    );
  }

  final TuyaConfig _cfg;
  final Socket _socket;
  late final StreamSubscription<Uint8List> _sub;
  late final Uint8List _realKey;
  late Uint8List _key;
  final BytesBuilder _buf = BytesBuilder(copy: false);
  Uint8List _pending = Uint8List(0);
  Completer<void>? _waiter;
  bool _closed = false;
  int _seq = 1;
  bool _device22 = false;

  bool get _is35 => _cfg.version >= 3.5;

  static Future<TuyaSession> open(
    TuyaConfig cfg, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final Socket socket;
    try {
      socket = await Socket.connect(cfg.host, cfg.port, timeout: timeout);
    } catch (e) {
      throw TuyaException('cannot connect to ${cfg.host}:${cfg.port} ($e)');
    }
    socket.setOption(SocketOption.tcpNoDelay, true);
    final s = TuyaSession._(cfg, socket);
    if (s._is35) {
      await s._negotiate();
    }
    return s;
  }

  Future<void> close() async {
    await _sub.cancel();
    _socket.destroy();
  }

  void _wake() {
    final w = _waiter;
    if (w != null && !w.isCompleted) w.complete();
  }

  // ---- framing ----
  Uint8List _versionHeader() {
    final v = _cfg.version.toStringAsFixed(1);
    return Uint8List.fromList([...utf8.encode(v), ...List<int>.filled(12, 0)]);
  }

  Uint8List _pack55aa(int cmd, Uint8List payload) {
    final head = ByteData(16)
      ..setUint32(0, _prefix55aa)
      ..setUint32(4, _seq++)
      ..setUint32(8, cmd)
      ..setUint32(12, payload.length + 8);
    final b = BytesBuilder()
      ..add(head.buffer.asUint8List())
      ..add(payload);
    final crc = _crc32(b.toBytes());
    final tail = ByteData(8)
      ..setUint32(0, crc)
      ..setUint32(4, _suffix55aa);
    b.add(tail.buffer.asUint8List());
    return b.toBytes();
  }

  Uint8List _pack6699(int cmd, Uint8List payload) {
    final head = ByteData(18)
      ..setUint32(0, _prefix6699)
      ..setUint16(4, 0)
      ..setUint32(6, _seq++)
      ..setUint32(10, cmd)
      ..setUint32(14, payload.length + 12 + 16);
    final headBytes = head.buffer.asUint8List();
    final iv = _randomBytes(12);
    final enc = _gcmEncrypt(
      _key,
      iv,
      payload,
      Uint8List.sublistView(headBytes, 4, 18),
    );
    final tail = ByteData(4)..setUint32(0, _suffix6699);
    return (BytesBuilder()
          ..add(headBytes)
          ..add(iv)
          ..add(enc)
          ..add(tail.buffer.asUint8List()))
        .toBytes();
  }

  void _send(Uint8List frame) => _socket.add(frame);

  /// Tries to cut one complete frame off the receive buffer.
  _Frame? _tryParse() {
    if (_buf.length > 0) {
      _pending = Uint8List.fromList([..._pending, ..._buf.takeBytes()]);
    }
    if (_pending.length < 4) return null;
    final bd = ByteData.sublistView(_pending);
    final prefix = bd.getUint32(0);
    if (prefix == _prefix55aa) {
      if (_pending.length < 16) return null;
      final len = bd.getUint32(12);
      final total = 16 + len;
      if (_pending.length < total) return null;
      final cmd = bd.getUint32(8);
      final body = Uint8List.sublistView(_pending, 16, total);
      final retcode = body.length >= 4
          ? ByteData.sublistView(body).getUint32(0)
          : 0;
      final payload = body.length >= 12
          ? Uint8List.fromList(body.sublist(4, body.length - 8))
          : Uint8List(0);
      _pending = Uint8List.fromList(_pending.sublist(total));
      return _Frame(cmd, payload, retcode);
    } else if (prefix == _prefix6699) {
      if (_pending.length < 18) return null;
      final len = bd.getUint32(14);
      final total = 18 + len + 4;
      if (_pending.length < total) return null;
      final cmd = bd.getUint32(10);
      final aad = Uint8List.fromList(_pending.sublist(4, 18));
      final iv = Uint8List.fromList(_pending.sublist(18, 30));
      final ct = Uint8List.fromList(_pending.sublist(30, 18 + len));
      _pending = Uint8List.fromList(_pending.sublist(total));
      Uint8List plain;
      try {
        plain = _gcmDecrypt(_key, iv, ct, aad);
      } catch (_) {
        throw TuyaException('message failed authentication (wrong local key?)');
      }
      var retcode = 0;
      if (plain.length >= 4 &&
          plain[0] == 0 &&
          plain[1] == 0 &&
          plain[2] == 0) {
        retcode = plain[3];
        plain = Uint8List.fromList(plain.sublist(4));
      }
      return _Frame(cmd, plain, retcode);
    } else {
      _pending = Uint8List(0);
      throw TuyaException('unexpected data from device');
    }
  }

  Future<_Frame> _next(Duration timeout) async {
    final end = DateTime.now().add(timeout);
    while (true) {
      final f = _tryParse();
      if (f != null) return f;
      if (_closed) throw TuyaException('device closed the connection');
      final left = end.difference(DateTime.now());
      if (left <= Duration.zero)
        throw TuyaException('timed out waiting for device');
      _waiter = Completer<void>();
      await _waiter!.future.timeout(left, onTimeout: () {});
    }
  }

  Future<_Frame> _expect(Set<int> cmds, Duration timeout) async {
    final end = DateTime.now().add(timeout);
    while (true) {
      final left = end.difference(DateTime.now());
      if (left <= Duration.zero)
        throw TuyaException('timed out waiting for reply');
      final f = await _next(left);
      if (cmds.contains(f.cmd)) return f;
    }
  }

  // ---- 3.5 session key negotiation ----
  Future<void> _negotiate() async {
    final localNonce = _randomBytes(16);
    _key = _realKey;
    _send(_pack6699(_cmdSessStart, localNonce));
    final r = await _expect({_cmdSessResp}, const Duration(seconds: 4));
    var p = r.payload;
    if (p.length >= 52 && p.length != 48)
      p = Uint8List.fromList(p.sublist(p.length - 48));
    if (p.length < 48) throw TuyaException('session negotiation: short reply');
    final remoteNonce = Uint8List.fromList(p.sublist(0, 16));
    final check = _hmacSha256(_realKey, localNonce);
    for (var i = 0; i < 32; i++) {
      if (check[i] != p[16 + i])
        throw TuyaException('session negotiation: wrong local key');
    }
    _send(_pack6699(_cmdSessFinish, _hmacSha256(_realKey, remoteNonce)));
    final x = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      x[i] = localNonce[i] ^ remoteNonce[i];
    }
    final enc = _gcmEncrypt(
      _realKey,
      Uint8List.fromList(localNonce.sublist(0, 12)),
      x,
      Uint8List(0),
    );
    _key = Uint8List.fromList(enc.sublist(0, 16));
  }

  // ---- json payload helpers ----
  Map<String, dynamic>? _parseJson(Uint8List bytes) {
    final s = utf8.decode(bytes, allowMalformed: true);
    final a = s.indexOf('{');
    final b = s.lastIndexOf('}');
    if (a < 0 || b < a) return null;
    try {
      final v = jsonDecode(s.substring(a, b + 1));
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _decode33(Uint8List payload) {
    if (payload.isEmpty) return null;
    var p = payload;
    if (p.length > 15 && p[0] == 0x33 && p[1] == 0x2e) {
      p = Uint8List.fromList(p.sublist(15));
    }
    if (p.isNotEmpty && p[0] == 0x7b) return _parseJson(p);
    if (p.length % 16 != 0) return null;
    try {
      return _parseJson(_ecb(_realKey, p, encrypt: false));
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _dpsOf(Map<String, dynamic>? j) {
    if (j == null) return {};
    final d = j['dps'] ?? (j['data'] is Map ? (j['data'] as Map)['dps'] : null);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  String get _t => (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();

  // ---- public operations ----
  Future<Map<String, dynamic>> status() async {
    if (_is35) {
      _send(_pack6699(_cmdDpQueryNew, _utf8('{}')));
      final f = await _expect({
        _cmdDpQueryNew,
        _cmdDpQuery,
        8,
      }, const Duration(seconds: 4));
      final dps = _dpsOf(_parseJson(f.payload));
      if (dps.isEmpty) throw TuyaException('empty status reply');
      return dps;
    }
    for (var attempt = 0; attempt < 2; attempt++) {
      late Uint8List body;
      late int cmd;
      if (_device22) {
        cmd = _cmdControlNew;
        body = _utf8(
          jsonEncode({
            'devId': _cfg.id,
            'uid': _cfg.id,
            't': _t,
            'dps': {'1': null},
          }),
        );
        body = Uint8List.fromList([
          ..._versionHeader(),
          ..._ecb(_realKey, body, encrypt: true),
        ]);
      } else {
        cmd = _cmdDpQuery;
        body = _ecb(
          _realKey,
          _utf8(
            jsonEncode({
              'gwId': _cfg.id,
              'devId': _cfg.id,
              'uid': _cfg.id,
              't': _t,
            }),
          ),
          encrypt: true,
        );
      }
      _send(_pack55aa(cmd, body));
      final f = await _expect({
        _cmdDpQuery,
        _cmdControlNew,
        8,
      }, const Duration(seconds: 4));
      final j = _decode33(f.payload);
      final text = j == null
          ? utf8.decode(f.payload, allowMalformed: true)
          : jsonEncode(j);
      if (!_device22 && text.contains('data unvalid')) {
        _device22 = true;
        continue;
      }
      final dps = _dpsOf(j);
      if (dps.isEmpty) throw TuyaException('empty status reply');
      return dps;
    }
    throw TuyaException('status failed');
  }

  Future<void> setDps(Map<String, dynamic> dps) async {
    if (_is35) {
      final json = _utf8(
        jsonEncode({
          'protocol': 5,
          't': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          'data': {'dps': dps},
        }),
      );
      _send(
        _pack6699(
          _cmdControlNew,
          Uint8List.fromList([..._versionHeader(), ...json]),
        ),
      );
    } else {
      final json = _utf8(
        jsonEncode({'devId': _cfg.id, 'uid': _cfg.id, 't': _t, 'dps': dps}),
      );
      final enc = _ecb(_realKey, json, encrypt: true);
      _send(
        _pack55aa(
          _cmdControl,
          Uint8List.fromList([..._versionHeader(), ...enc]),
        ),
      );
    }
    try {
      final f = await _expect({
        _cmdControl,
        _cmdControlNew,
      }, const Duration(seconds: 3));
      if (f.retcode != 0)
        throw TuyaException('device rejected the command (code ${f.retcode})');
    } on TuyaException catch (e) {
      if (!e.message.startsWith('timed out')) rethrow;
      // Some devices apply the change without acknowledging; the caller verifies by reading back.
    }
  }
}

/// Convenience wrapper: opens a session per call.
class TuyaDevice {
  TuyaDevice(this.config);
  final TuyaConfig config;

  // These devices accept very few connections: one session at a time per device, never overlapping.
  static final Map<String, Future<void>> _tail = {};

  Future<T> withSession<T>(Future<T> Function(TuyaSession s) body) {
    final prev = _tail[config.host] ?? Future<void>.value();
    final done = Completer<void>();
    _tail[config.host] = done.future;
    return prev
        .catchError((_) {})
        .then((_) => _run(body).timeout(const Duration(seconds: 25)))
        .whenComplete(done.complete);
  }

  Future<T> _run<T>(Future<T> Function(TuyaSession s) body) async {
    final s = await TuyaSession.open(config);
    try {
      return await body(s);
    } finally {
      await s.close();
    }
  }

  Future<Map<String, dynamic>> status() => withSession((s) => s.status());

  Future<void> setDps(Map<String, dynamic> dps) =>
      withSession((s) => s.setDps(dps));

  /// Sets a switch and confirms by reading the state back.
  Future<void> setSwitch(bool on, {int dp = 1}) => withSession((s) async {
    await s.setDps({'$dp': on});
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final st = await s.status();
    if (st['$dp'] != on)
      throw TuyaException('switch $dp did not change to $on');
  });
}
