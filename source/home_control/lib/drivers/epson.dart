/// Epson projector control through its built-in web server.
///
/// Status comes from the authenticated status page (HTTP Digest, user EPSONWEB):
/// `laserstatus` reads "On" while the projector runs and is empty otherwise.
/// Power is toggled with the web remote's power key, so every press is guarded by
/// a status read and followed by a verification read. There are NO automatic retries.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;

enum EpsonPower { on, notOn, unknown }

class EpsonResult {
  const EpsonResult(this.ok, this.message);
  final bool ok;
  final String message;
  @override
  String toString() => message;
}

/// What the projector's status page reports. Fields are empty while the projector is off.
class ProjectorInfo {
  ProjectorInfo(this.power, this.fields);
  final EpsonPower power;
  final Map<String, String> fields;

  String get laser => fields['laserstatus'] ?? '';
  String get tempLevel => fields['temp-level'] ?? '';
  String get tempStatus => fields['temp-status'] ?? '';
  String get source => fields['source'] ?? '';
  String get lumiMode => fields['lumimode'] ?? '';

  /// One readable line for the projector tile, built only from fields that have a value.
  String get summary {
    final parts = <String>[];
    if (laser.isNotEmpty) parts.add('laser $laser');
    if (tempStatus.isNotEmpty) parts.add('temp $tempStatus');
    if (tempLevel.isNotEmpty) parts.add(tempLevel);
    if (source.isNotEmpty) parts.add('source $source');
    if (lumiMode.isNotEmpty) parts.add('light $lumiMode');
    return parts.join('  -  ');
  }
}

class EpsonProjector {
  EpsonProjector(this.host, {this.user = 'EPSONWEB', this.password = ''});

  final String host;
  final String user;
  final String password;

  static final _rng = Random.secure();

  String _md5(String s) => crypto.md5.convert(utf8.encode(s)).toString();

  Map<String, String> _parseChallenge(String header) {
    final out = <String, String>{};
    final re = RegExp(r'(\w+)=(?:"([^"]*)"|([^,\s]+))');
    for (final m in re.allMatches(header)) {
      out[m.group(1)!.toLowerCase()] = m.group(2) ?? m.group(3)!;
    }
    return out;
  }

  String _digestHeader(String method, String uri, Map<String, String> ch) {
    final realm = ch['realm'] ?? '';
    final nonce = ch['nonce'] ?? '';
    final qop = (ch['qop'] ?? '').split(',').first.trim();
    final cnonce = List<int>.generate(
      8,
      (_) => _rng.nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    const nc = '00000001';
    final ha1 = _md5('$user:$realm:$password');
    final ha2 = _md5('$method:$uri');
    final response = qop.isEmpty
        ? _md5('$ha1:$nonce:$ha2')
        : _md5('$ha1:$nonce:$nc:$cnonce:$qop:$ha2');
    final sb = StringBuffer(
      'Digest username="$user", realm="$realm", nonce="$nonce", uri="$uri", response="$response"',
    );
    if (qop.isNotEmpty) sb.write(', qop=$qop, nc=$nc, cnonce="$cnonce"');
    if (ch.containsKey('opaque')) sb.write(', opaque="${ch['opaque']}"');
    return sb.toString();
  }

  // The projector copes badly with overlapping requests, and now the Home page keeps reading its status
  // while a scene is running. So: one request at a time per projector.
  static final Map<String, Future<void>> _tail = {};

  Future<String> _request(
    String method,
    String path, {
    String? body,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 20),
    bool digest = false,
  }) {
    final prev = _tail[host] ?? Future<void>.value();
    final done = Completer<void>();
    _tail[host] = done.future;
    return prev
        .catchError((_) {})
        .then(
          (_) => _requestRaw(
            method,
            path,
            body: body,
            headers: headers,
            timeout: timeout,
            digest: digest,
          ).timeout(const Duration(seconds: 50)),
        )
        .whenComplete(done.complete);
  }

  Future<String> _requestRaw(
    String method,
    String path, {
    String? body,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 20),
    bool digest = false,
  }) async {
    // The projector closes the connection after a 401, so every request gets its own client.
    Future<HttpClientResponse> go(
      HttpClient client,
      String m,
      String? auth,
      String? payload,
    ) async {
      final req = await client.openUrl(m, Uri.parse('http://$host$path'));
      req.persistentConnection = false;
      headers?.forEach(req.headers.set);
      if (auth != null) req.headers.set('Authorization', auth);
      if (payload != null) {
        req.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
        );
        req.add(utf8.encode(payload));
      }
      return req.close().timeout(timeout);
    }

    Future<(int, String, String)> once(
      String m,
      String? auth,
      String? payload,
    ) async {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 4);
      try {
        final resp = await go(client, m, auth, payload);
        final challenge = resp.headers.value('www-authenticate') ?? '';
        final text = await resp.transform(utf8.decoder).join().timeout(timeout);
        return (resp.statusCode, text, challenge);
      } finally {
        client.close(force: true);
      }
    }

    String? auth;
    if (digest) {
      final probe = await once('GET', null, null);
      if (probe.$1 == 401)
        auth = _digestHeader(method, path, _parseChallenge(probe.$3));
    }
    final r = await once(method, auth, body);
    if (r.$1 >= 400)
      throw HttpException('HTTP ${r.$1}', uri: Uri.parse('http://$host$path'));
    return r.$2;
  }

  /// Raw status JSON fields, or null if the projector could not be read.
  Future<Map<String, dynamic>?> readStatusFields() async {
    try {
      final text = await _request(
        'POST',
        '/cgi-bin/webconf',
        body: 'page=70',
        headers: {
          'Referer': 'http://$host/cgi-bin/WebControl/Status_Information',
        },
        digest: true,
        timeout: const Duration(seconds: 10),
      );
      final v = jsonDecode(text);
      lastError = null;
      return v is Map<String, dynamic> ? v : null;
    } catch (e) {
      lastError = e.toString();
      return null;
    }
  }

  /// Why the last status read failed (for diagnostics), or null.
  String? lastError;

  Future<EpsonPower> power() async => (await info()).power;

  /// Power plus the other readings on the status page, in one read.
  Future<ProjectorInfo> info() async {
    final f = await readStatusFields();
    if (f == null) return ProjectorInfo(EpsonPower.unknown, const {});
    final clean = <String, String>{
      for (final e in f.entries)
        if (e.key != 'dummy') e.key: e.value.toString().trim(),
    };
    final laser = clean['laserstatus'] ?? '';
    return ProjectorInfo(
      laser.toLowerCase() == 'on' ? EpsonPower.on : EpsonPower.notOn,
      clean,
    );
  }

  Future<void> _pressPower() => _request(
    'GET',
    '/cgi-bin/Remote/directsend?KEY=3B',
    headers: {'Referer': 'http://$host/cgi-bin/Remote/webremote'},
    timeout: const Duration(seconds: 25),
  );

  Future<EpsonPower> _waitFor(EpsonPower want, Duration timeout) async {
    final end = DateTime.now().add(timeout);
    var last = EpsonPower.unknown;
    while (DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(seconds: 3));
      last = await power();
      if (last == want) return last;
    }
    return last;
  }

  /// One power press when the projector is off. Never repeats.
  Future<EpsonResult> turnOn({
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final before = await power();
    if (before == EpsonPower.on)
      return const EpsonResult(true, 'Projector already on');
    if (before == EpsonPower.unknown)
      return const EpsonResult(
        false,
        'Cannot read the projector status, nothing sent',
      );
    try {
      await _pressPower();
    } catch (e) {
      return EpsonResult(false, 'Power key request failed: $e');
    }
    final after = await _waitFor(EpsonPower.on, timeout);
    return after == EpsonPower.on
        ? const EpsonResult(true, 'Projector is on')
        : const EpsonResult(
            false,
            'Power key sent but the status did not change to On',
          );
  }

  /// Double press (2 s apart) only when the status reads On. Never repeats.
  Future<EpsonResult> turnOff({
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final before = await power();
    if (before == EpsonPower.notOn)
      return const EpsonResult(true, 'Projector already off');
    if (before == EpsonPower.unknown)
      return const EpsonResult(
        false,
        'Cannot read the projector status, nothing sent',
      );
    try {
      await _pressPower();
      await Future<void>.delayed(const Duration(seconds: 2));
      await _pressPower();
    } catch (e) {
      return EpsonResult(false, 'Power key request failed: $e');
    }
    final after = await _waitFor(EpsonPower.notOn, timeout);
    return after == EpsonPower.notOn
        ? const EpsonResult(true, 'Projector is off')
        : const EpsonResult(
            false,
            'Power keys sent but the status still reads On',
          );
  }
}
