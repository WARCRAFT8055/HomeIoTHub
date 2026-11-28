/// Denon AVR telnet control (port 23). One shared connection, commands go out at once.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Raw volume that the AVR displays as 0 dB. The AVR's own volume limit enforces the ceiling;
/// the app never goes above this either.
const double denonZeroDb = 80.0;

class DenonState {
  DenonState({
    this.power,
    this.volume,
    this.volumeMax,
    this.input,
    this.mute,
    this.soundMode,
    this.audioFormat,
    this.zone2On,
    this.zone2Source,
    this.eco,
  });

  final String? power; // 'ON' | 'STANDBY'
  final double?
  volume; // raw 0..98 scale as telnet reports it (35.5 = -44.5 dB)
  final double? volumeMax;
  final String? input; // raw code, e.g. SAT/CBL
  final bool? mute;
  final String? soundMode;
  final String? audioFormat;
  final bool? zone2On;
  final String? zone2Source; // raw source code of Zone 2, e.g. NET
  final String? eco; // 'ON' | 'AUTO' | 'OFF'

  bool get isOn => power == 'ON';

  /// This state with the given fields replaced (the AVR's own echoes patch single values).
  DenonState copyWith({
    String? power,
    double? volume,
    double? volumeMax,
    bool? mute,
  }) => DenonState(
    power: power ?? this.power,
    volume: volume ?? this.volume,
    volumeMax: volumeMax ?? this.volumeMax,
    input: input,
    mute: mute ?? this.mute,
    soundMode: soundMode,
    audioFormat: audioFormat,
    zone2On: zone2On,
    zone2Source: zone2Source,
    eco: eco,
  );

  /// A fresh reading that is missing a value (a reply that came late) keeps it from [old].
  DenonState fillFrom(DenonState? old) => old == null
      ? this
      : DenonState(
          power: power ?? old.power,
          volume: volume ?? old.volume,
          volumeMax: volumeMax ?? old.volumeMax,
          input: input ?? old.input,
          mute: mute ?? old.mute,
          soundMode: soundMode ?? old.soundMode,
          audioFormat: audioFormat ?? old.audioFormat,
          zone2On: zone2On ?? old.zone2On,
          zone2Source: zone2Source ?? old.zone2Source,
          eco: eco ?? old.eco,
        );

  /// dB as shown on the AVR menus: 0 dB is raw 80.
  double? get volumeDb => volume == null ? null : volume! - denonZeroDb;
  double? get volumeMaxDb =>
      volumeMax == null ? null : volumeMax! - denonZeroDb;

  @override
  String toString() =>
      'DenonState(power=$power vol=$volume/$volumeMax input=$input mute=$mute mode=$soundMode fmt=$audioFormat z2=$zone2On/$zone2Source eco=$eco)';
}

/// An input the user can pick (code -> label as named on the Denon).
class DenonInput {
  const DenonInput(this.code, this.label);
  final String code;
  final String label;
}

class DenonSoundMode {
  const DenonSoundMode(this.label, this.command);
  final String label;
  final String command;
}

const denonSoundModes = <DenonSoundMode>[
  DenonSoundMode('Auto', 'MSAUTO'),
  DenonSoundMode('Dolby Surround', 'MSDOLBY DIGITAL'),
  DenonSoundMode('Stereo', 'MSSTEREO'),
  DenonSoundMode('Direct', 'MSDIRECT'),
  DenonSoundMode('Pure Direct', 'MSPURE DIRECT'),
  DenonSoundMode('Movie', 'MSMOVIE'),
  DenonSoundMode('Music', 'MSMUSIC'),
  DenonSoundMode('Game', 'MSGAME'),
];

/// Remote-control keys (the cursor keys act on the on-screen menu).
enum DenonKey {
  up('MNCUP'),
  down('MNCDN'),
  left('MNCLT'),
  right('MNCRT'),
  enter('MNENT'),
  back('MNRTN'),
  info('MNINF'),
  option('MNOPT'),
  setup('MNMEN ON');

  const DenonKey(this.command);
  final String command;
}

const _z2Sources = <String>{
  'PHONO',
  'CD',
  'TUNER',
  'DVD',
  'BD',
  'TV',
  'SAT/CBL',
  'MPLAY',
  'GAME',
  'GAME1',
  'GAME2',
  'AUX1',
  'AUX2',
  'NET',
  'PANDORA',
  'SIRIUSXM',
  'SPOTIFY',
  'LASTFM',
  'FLICKR',
  'IRADIO',
  'SERVER',
  'FAVORITES',
  'USB/IPOD',
  'USB',
  'IPD',
  'IRP',
  'FVP',
  'BT',
  'HDRADIO',
  'SOURCE',
  '8K',
  'CBL/SAT',
};

/// One open connection per AVR, shared by everything in the app (the Denon serves very few telnet
/// clients, so there is never more than one). It closes itself a few seconds after the last use,
/// later while the volume is being used. Everything the AVR prints (the echo of every change, also
/// from its own remote or another app) arrives on [lines] as it happens.
class _DenonLink {
  _DenonLink(this.host, this.port);

  static final Map<String, _DenonLink> _all = {};
  static _DenonLink of(String host, int port) =>
      _all.putIfAbsent('$host:$port', () => _DenonLink(host, port));

  static const _idle = Duration(seconds: 4);

  /// A link that has heard nothing for this long is replaced before a write: the status poll talks to
  /// the AVR every few seconds, so silence this long means the connection quietly died.
  static const _stale = Duration(seconds: 12);

  final String host;
  final int port;
  Socket? _socket;
  Future<Socket>? _connecting;
  String _partial = '';
  DateTime _lastRx = DateTime.now();
  Timer? _idleTimer;
  DateTime _holdUntil = DateTime.fromMillisecondsSinceEpoch(0);
  final _lines = StreamController<String>.broadcast(sync: true);

  Stream<String> get lines => _lines.stream;

  Future<Socket> _ensure(Duration timeout) {
    final s = _socket;
    if (s != null && DateTime.now().difference(_lastRx) > _stale) {
      _drop(s);
    } else if (s != null) {
      return Future.value(s);
    }
    return _connecting ??= _connect(
      timeout,
    ).whenComplete(() => _connecting = null);
  }

  Future<Socket> _connect(Duration timeout) async {
    final s = await Socket.connect(host, port, timeout: timeout);
    s.setOption(SocketOption.tcpNoDelay, true);
    _socket = s;
    _partial = '';
    _lastRx = DateTime.now();
    s
        .cast<List<int>>()
        .transform(latin1.decoder)
        .listen(
          _onData,
          onError: (_) => _drop(s),
          onDone: () => _drop(s),
          cancelOnError: true,
        );
    return s;
  }

  void _onData(String chunk) {
    _lastRx = DateTime.now();
    final parts = (_partial + chunk).split('\r');
    _partial = parts.removeLast();
    for (final l in parts) {
      if (l.isNotEmpty) _lines.add(l);
    }
  }

  void _drop(Socket s) {
    if (identical(_socket, s)) _socket = null;
    s.destroy();
  }

  /// Writes one command at once; returns when it has left the phone, not when the AVR answered.
  /// A dead connection is replaced once.
  Future<void> write(
    String command, {
    Duration connectTimeout = const Duration(seconds: 3),
  }) async {
    for (var attempt = 0; ; attempt++) {
      final s = await _ensure(connectTimeout);
      try {
        s.add(latin1.encode('$command\r'));
        await s.flush();
        _touch();
        return;
      } catch (_) {
        _drop(s);
        if (attempt >= 1) rethrow;
      }
    }
  }

  /// Keeps the connection open for [d] after the last write (volume is being used).
  void hold(Duration d) {
    final until = DateTime.now().add(d);
    if (until.isAfter(_holdUntil)) _holdUntil = until;
    _touch();
  }

  void _touch() {
    _idleTimer?.cancel();
    final now = DateTime.now();
    var until = now.add(_idle);
    if (_holdUntil.isAfter(until)) until = _holdUntil;
    _idleTimer = Timer(until.difference(now), close);
  }

  void close() {
    _idleTimer?.cancel();
    _idleTimer = null;
    final s = _socket;
    _socket = null;
    s?.destroy();
  }
}

class DenonAvr {
  DenonAvr(this.host, {this.port = 23});

  final String host;
  final int port;

  /// How long the connection stays open after a volume or key press, so the next press is instant.
  static const _hold = Duration(seconds: 30);

  _DenonLink get _link => _DenonLink.of(host, port);

  /// Every line the AVR prints while the shared connection is open: the echo of each change,
  /// including ones made with its own remote or another app (MV55, MUON, PWSTANDBY ...).
  Stream<String> get lines => _link.lines;

  /// Closes the shared connection (it also closes itself shortly after the last use).
  void disconnect() => _link.close();

  /// One query or command batch at a time per AVR, so replies are not mixed up. Volume and key
  /// presses do not wait in this queue.
  static final Map<String, Future<void>> _tail = {};

  Future<T> _serial<T>(Future<T> Function() f) {
    final prev = _tail[host] ?? Future<void>.value();
    final done = Completer<void>();
    _tail[host] = done.future;
    return prev.catchError((_) {}).then((_) => f()).whenComplete(done.complete);
  }

  /// Sends [commands] one after the other, [settle] apart, and returns all lines the AVR printed.
  Future<List<String>> send(
    List<String> commands, {
    Duration settle = const Duration(milliseconds: 700),
    Duration connectTimeout = const Duration(seconds: 3),
  }) => _serial(
    () => _send(
      commands,
      settle: settle,
      connectTimeout: connectTimeout,
    ).timeout(const Duration(seconds: 20)),
  );

  Future<List<String>> _send(
    List<String> commands, {
    required Duration settle,
    required Duration connectTimeout,
  }) async {
    final link = _link;
    final got = <String>[];
    final sub = link.lines.listen(got.add);
    try {
      for (final c in commands) {
        await link.write(c, connectTimeout: connectTimeout);
        await Future<void>.delayed(settle);
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    } finally {
      await sub.cancel();
    }
    return got;
  }

  /// Fast request/reply: the commands go out 60 ms apart (the AVR wants at least 50 ms between
  /// them) and it returns as soon as the AVR has been quiet for [quiet], instead of waiting a fixed
  /// time per command.
  Future<List<String>> _exchange(
    List<String> commands, {
    Duration gap = const Duration(milliseconds: 60),
    Duration quiet = const Duration(milliseconds: 220),
    Duration max = const Duration(milliseconds: 2500),
  }) => _serial(() async {
    final link = _link;
    final got = <String>[];
    var last = DateTime.now();
    final sub = link.lines.listen((l) {
      got.add(l);
      last = DateTime.now();
    });
    try {
      for (final c in commands) {
        await link.write(c);
        await Future<void>.delayed(gap);
      }
      last = DateTime.now();
      final end = DateTime.now().add(max);
      while (DateTime.now().isBefore(end) &&
          DateTime.now().difference(last) < quiet) {
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
    } finally {
      await sub.cancel();
    }
    return got;
  }).timeout(const Duration(seconds: 10));

  /// One command that needs no reply, out at once (no queue, no wait).
  Future<void> _fast(String command) async {
    final link = _link;
    link.hold(_hold);
    await link.write(command);
  }

  static String? _first(List<String> lines, String prefix, {String? exclude}) {
    for (final l in lines) {
      if (l.startsWith(prefix) && (exclude == null || !l.startsWith(exclude))) {
        return l;
      }
    }
    return null;
  }

  /// 'MV35' -> 35.0, 'MV355' -> 35.5, 'MV05' -> 5.0, 'MV005' -> 0.5
  static double? parseVolume(String s) {
    final digits = s.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return null;
    if (digits.length >= 3) return int.parse(digits) / 10.0;
    return int.parse(digits).toDouble();
  }

  static DenonState parse(List<String> lines) {
    final pw = _first(lines, 'PW');
    final mv = _first(lines, 'MV', exclude: 'MVMAX');
    final mx = _first(lines, 'MVMAX');
    final si = _first(lines, 'SI');
    final mu = _first(lines, 'MU');
    final ms = _first(lines, 'MS');
    final sysmi = _first(lines, 'SYSMI');
    final z2 = lines.where((l) => l == 'Z2ON' || l == 'Z2OFF').isEmpty
        ? null
        : lines.lastWhere((l) => l == 'Z2ON' || l == 'Z2OFF') == 'Z2ON';
    String? z2src;
    String? eco;
    for (final l in lines) {
      if (l.startsWith('Z2') && _z2Sources.contains(l.substring(2).trim())) {
        z2src = l.substring(2).trim();
      }
      if (l == 'ECOON' || l == 'ECOAUTO' || l == 'ECOOFF') eco = l.substring(3);
    }
    return DenonState(
      power: pw == null ? null : pw.substring(2),
      volume: mv == null ? null : parseVolume(mv.substring(2)),
      volumeMax: mx == null ? null : parseVolume(mx.substring(5)),
      input: si?.substring(2),
      mute: mu == null ? null : mu.substring(2) == 'ON',
      soundMode: ms?.substring(2),
      audioFormat: sysmi?.substring(5).trim(),
      zone2On: z2,
      zone2Source: z2src,
      eco: eco,
    );
  }

  Future<DenonState> query() async {
    final got = await _exchange([
      'PW?',
      'MV?',
      'SI?',
      'MU?',
      'MS?',
      'Z2?',
      'ECO?',
    ]);
    return parse(got);
  }

  Future<DenonState?> tryQuery() async {
    try {
      return await query();
    } catch (_) {
      return null;
    }
  }

  Future<void> _cmd(String command) => _exchange(
    [command],
    quiet: const Duration(milliseconds: 150),
    max: const Duration(milliseconds: 700),
  );

  Future<void> powerOn() => _cmd('PWON');
  Future<void> standby() => _cmd('PWSTANDBY');
  Future<void> zone2Off() => _cmd('Z2OFF');

  /// Zone 2 on with a source, as the Denon app does it. [input] is a source code such as NET.
  Future<void> zone2On(String input) => _exchange(
    ['Z2ON', 'Z2$input'],
    gap: const Duration(milliseconds: 250),
    quiet: const Duration(milliseconds: 200),
  );

  Future<void> setMute(bool on) => _cmd(on ? 'MUON' : 'MUOFF');
  Future<void> selectInput(String code) => _cmd('SI$code');
  Future<void> setSoundMode(String command) => _cmd(command);

  /// One step (0.5 dB) louder or quieter, out at once. The AVR echoes the new level on [lines].
  Future<void> volumeUp() => _fast('MVUP');
  Future<void> volumeDown() => _fast('MVDOWN');

  /// One remote key press (no reply needed), out at once.
  Future<void> key(DenonKey k) => _fast(k.command);

  /// 'ON' | 'AUTO' | 'OFF'
  Future<void> setEco(String mode) => _fast('ECO$mode');

  Future<void> sendQuick(String command) => _fast(command);

  /// Volume in dB as the AVR menus show it (-80 .. 0). Never above 0 dB, whatever the AVR allows.
  Future<void> setVolumeDb(double db) => setVolume(db + denonZeroDb);

  /// Raw volume (0..98 scale) in 0.5 steps, never above 0 dB. Out at once; the AVR echoes the result
  /// on [lines]. Safe to call many times a second (a slider drag).
  Future<void> setVolume(double v) {
    final c = (v.clamp(0.0, denonZeroDb) * 2).round() / 2;
    final whole = c.truncate();
    final half = (c - whole) >= 0.5;
    return _fast('MV${whole.toString().padLeft(2, '0')}${half ? '5' : ''}');
  }

  /// Polls until the AVR answers `PW?` (boot after power returns takes ~70 s).
  Future<bool> waitReachable({
    Duration timeout = const Duration(seconds: 150),
    Duration every = const Duration(seconds: 3),
  }) async {
    final end = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(end)) {
      final s = await tryQuery();
      if (s?.power != null) return true;
      await Future<void>.delayed(every);
    }
    return false;
  }

  Future<bool> waitPower(
    String want, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final end = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(end)) {
      final s = await tryQuery();
      if (s?.power == want) return true;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    return false;
  }

  /// Inputs configured (not deleted) on the AVR, with the names set on the AVR itself.
  Future<List<DenonInput>> inputs() async {
    final names = await send([
      'SSFUN ?',
    ], settle: const Duration(milliseconds: 1500));
    final flags = await send([
      'SSSOD ?',
    ], settle: const Duration(milliseconds: 1500));
    final used = <String>{
      for (final l in flags)
        if (l.startsWith('SSSOD') && l.endsWith(' USE'))
          l.substring(5, l.length - 4),
    };
    final out = <DenonInput>[];
    for (final l in names) {
      if (!l.startsWith('SSFUN') || l.startsWith('SSFUN END')) continue;
      final rest = l.substring(5);
      final sp = rest.indexOf(' ');
      if (sp < 0) continue;
      final code = rest.substring(0, sp);
      final label = rest.substring(sp + 1).trim();
      if (used.contains(code))
        out.add(DenonInput(code, label.isEmpty ? code : label));
    }
    if (used.contains('NET') && !out.any((i) => i.code == 'NET')) {
      out.add(const DenonInput('NET', 'HEOS Music'));
    }
    return out;
  }
}
