/// WLED JSON API client.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class WledTheme {
  const WledTheme(
    this.name,
    this.effect,
    this.palette, {
    this.speed = 120,
    this.intensity = 160,
    this.brightness = 110,
  });
  final String name;
  final int effect;
  final int palette;
  final int speed;
  final int intensity;
  final int brightness;
}

/// Effect and palette ids as found on this WLED build (0.15.x).
const wledThemes = <WledTheme>[
  WledTheme('Aurora borealis', 38, 50),
  WledTheme('Ember fireplace', 66, 35, brightness: 100),
  WledTheme('Deep ocean', 67, 9, brightness: 100),
  WledTheme('Cinema glow', 2, 13, brightness: 90),
];

class WledState {
  WledState(
    this.on,
    this.brightness,
    this.effect,
    this.palette,
    this.color, {
    this.speed = 128,
    this.intensity = 128,
  });
  final bool on;
  final int brightness;
  final int effect;
  final int palette;
  final List<int> color;
  final int speed;
  final int intensity;
}

class Wled {
  Wled(this.host);
  final String host;

  /// WLED's web server answers 400 to chunked request bodies, so every body is sent with a
  /// fixed Content-Length. One quick retry covers a request that landed while it was busy.
  Future<Object?> _call(String method, String path, [Object? body]) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 4);
      try {
        final req = await client.openUrl(
          method,
          Uri.parse('http://$host$path'),
        );
        req.persistentConnection = false;
        if (body != null) {
          final bytes = utf8.encode(jsonEncode(body));
          req.headers.contentType = ContentType.json;
          req.contentLength = bytes.length;
          req.add(bytes);
        }
        final resp = await req.close().timeout(const Duration(seconds: 6));
        final text = await resp
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 6));
        if (resp.statusCode >= 400)
          throw HttpException(
            'HTTP ${resp.statusCode} ${text.isEmpty ? '' : text}'.trim(),
          );
        return text.isEmpty ? null : jsonDecode(text);
      } catch (e) {
        lastError = e;
        await Future<void>.delayed(const Duration(milliseconds: 400));
      } finally {
        client.close(force: true);
      }
    }
    throw lastError!;
  }

  Future<Map<String, dynamic>> _json(
    String method,
    String path, [
    Object? body,
  ]) async =>
      (await _call(method, path, body) as Map<String, dynamic>?) ?? const {};

  Future<WledState> state() async {
    final j = await _json('GET', '/json/state');
    final seg = (j['seg'] as List).first as Map<String, dynamic>;
    final col = ((seg['col'] as List).first as List).cast<int>();
    return WledState(
      j['on'] as bool,
      j['bri'] as int,
      seg['fx'] as int,
      seg['pal'] as int,
      col,
      speed: (seg['sx'] as num?)?.toInt() ?? 128,
      intensity: (seg['ix'] as num?)?.toInt() ?? 128,
    );
  }

  Future<bool> reachable() async {
    try {
      await state();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> setPower(bool on) => _json('POST', '/json/state', {'on': on});

  /// Brightness only: does not switch the strip on (used while fading out).
  Future<void> setBrightnessOnly(int bri) =>
      _json('POST', '/json/state', {'bri': bri.clamp(1, 255)});

  /// Off, but with [bri] stored so the next switch-on is not dark.
  Future<void> setOffKeeping(int bri) =>
      _json('POST', '/json/state', {'on': false, 'bri': bri.clamp(1, 255)});

  /// Dims the strip over [seconds] and switches it off. Returns false if it was already off.
  Future<bool> fadeOut(int seconds) async {
    final s = await state();
    if (!s.on) return false;
    final start = s.brightness;
    final steps = (seconds ~/ 2).clamp(5, 40);
    for (var i = 1; i <= steps; i++) {
      await setBrightnessOnly((start - (start - 1) * i / steps).round());
      await Future<void>.delayed(
        Duration(milliseconds: seconds * 1000 ~/ steps),
      );
    }
    await setOffKeeping(start);
    return true;
  }

  Future<void> setBrightness(int bri) =>
      _json('POST', '/json/state', {'on': true, 'bri': bri.clamp(1, 255)});

  /// Solid colour (effect 0).
  Future<void> setColor(int r, int g, int b) => _json('POST', '/json/state', {
    'on': true,
    'seg': [
      {
        'id': 0,
        'fx': 0,
        'col': [
          [r, g, b],
        ],
      },
    ],
  });

  Future<void> setEffect(int fx) => _json('POST', '/json/state', {
    'on': true,
    'seg': [
      {'id': 0, 'fx': fx},
    ],
  });

  Future<void> setPalette(int pal) => _json('POST', '/json/state', {
    'on': true,
    'seg': [
      {'id': 0, 'pal': pal},
    ],
  });

  Future<void> setSpeed(int sx) => _json('POST', '/json/state', {
    'seg': [
      {'id': 0, 'sx': sx.clamp(0, 255)},
    ],
  });

  Future<void> setIntensity(int ix) => _json('POST', '/json/state', {
    'seg': [
      {'id': 0, 'ix': ix.clamp(0, 255)},
    ],
  });

  Future<void> applyTheme(WledTheme t) => _json('POST', '/json/state', {
    'on': true,
    'bri': t.brightness,
    'seg': [
      {
        'id': 0,
        'fx': t.effect,
        'pal': t.palette,
        'sx': t.speed,
        'ix': t.intensity,
      },
    ],
  });

  /// Effect names, index = effect id.
  Future<List<String>> effects() async =>
      ((await _call('GET', '/json/effects')) as List).cast<String>();

  /// Palette names, index = palette id.
  Future<List<String>> palettes() async =>
      ((await _call('GET', '/json/palettes')) as List).cast<String>();

  /// Named presets stored on the device (id -> name).
  Future<Map<int, String>> presets() async {
    try {
      final m = await _json('GET', '/presets.json');
      final out = <int, String>{};
      m.forEach((k, v) {
        final id = int.tryParse(k);
        if (id != null && id > 0 && v is Map && v['n'] != null)
          out[id] = v['n'].toString();
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> applyPreset(int id) => _json('POST', '/json/state', {'ps': id});
}
