import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../config/devices.dart';
import '../drivers/denon.dart';
import '../drivers/epson.dart';
import '../drivers/pc_agent.dart';
import '../drivers/tv_remote.dart';
import '../drivers/wled.dart';
import '../drivers/wol.dart';
import 'app_log.dart';
import 'scene_devices.dart';
import 'scenes.dart';

/// One shutdown look: a WLED theme plus whether it is in the rotation.
class Look {
  Look(this.theme, {this.on = true, this.custom = false});
  final WledTheme theme;
  bool on;
  final bool custom;
  String get name => theme.name;

  Map<String, Object?> toJson() => {
    'n': theme.name,
    'fx': theme.effect,
    'pal': theme.palette,
    'sx': theme.speed,
    'ix': theme.intensity,
    'bri': theme.brightness,
    'on': on,
    'custom': custom,
  };

  static Look fromJson(Map<String, dynamic> j) => Look(
    WledTheme(
      j['n'] as String,
      j['fx'] as int,
      j['pal'] as int,
      speed: j['sx'] as int,
      intensity: j['ix'] as int,
      brightness: j['bri'] as int,
    ),
    on: j['on'] as bool? ?? true,
    custom: j['custom'] as bool? ?? false,
  );
}

/// Live state of the home plus the scene runner. UI listens to this.
///
/// Every device is polled on its own with a hard time limit, so one slow or dead device can
/// never freeze the others. A device is only shown as "no answer" after three reads in a row
/// failed, so one refused connection no longer flips a tile.
class HomeController extends ChangeNotifier {
  HomeController(this.cfg);

  final HomeConfig cfg;

  // ---- live state ----
  DenonState? denon; // null = unreachable
  DateTime? denonDownSince;
  ProjectorInfo projectorInfo = ProjectorInfo(EpsonPower.unknown, const {});
  EpsonPower get projector => projectorInfo.power;
  WledState? wled; // null = unreachable
  bool? avrPlugOn;
  double? avrWatts;
  bool? stereoOn;
  bool? wledPowerOn;
  BulbReading? bulb; // null = unreachable
  int? bulbTemp; // 0 warm .. 1000 cool
  bool? get bulbOn => bulb?.on;
  SeenVia? pcSeen; // null = not checked yet
  PcAgentStatus? pcAgent; // null = helper not answering
  bool? get pcUp =>
      pcSeen == null ? null : (pcSeen != SeenVia.none || pcAgent != null);

  List<DenonInput> inputs = [];
  bool inputsFromAvr = false;
  List<String> wledEffects = [];
  List<String> wledPalettes = [];
  Map<int, String> wledPresets = {};
  List<String> colourFavourites = [];
  final Map<String, DateTime> lastOk = {};

  // ---- shutdown looks ----
  List<Look> looks = [for (final t in wledThemes) Look(t)];
  String lookMode = 'random'; // random | cycle | same
  List<String> lookHistory = []; // newest first
  int _cycle = 0;
  Look? tonight;

  // ---- settings that are not in HomeConfig ----
  bool keepRunning = true;
  String get tvHost => cfg.tvHost;
  set tvHost(String v) => cfg.tvHost = v;
  bool get tvPaired => cfg.tvPaired;
  set tvPaired(bool v) => cfg.tvPaired = v;

  /// The three sound-mode keys: the mode each one selects.
  List<String> modeKeys = ['Music', 'Movie', 'Auto'];
  TvRemote? _tv;

  // ---- scene state ----
  bool sceneRunning = false;
  String? sceneName;
  final List<SceneLogEntry> log = [];
  CancelToken? _cancel;

  /// Finished steps (and warnings or errors), for the Home checklist.
  List<SceneLogEntry> get doneSteps => [
    for (final e in log)
      if (e.level != LogLevel.info) e,
  ];

  /// What the scene is doing right now, while it runs.
  String? get currentStep =>
      sceneRunning && log.isNotEmpty && log.last.level == LogLevel.info
      ? log.last.text
      : null;

  Timer? _timer;
  final Map<String, bool> _busy = {};
  final Map<String, int> _misses = {};
  final Set<String> _down = {};
  bool _disposed = false;
  bool _wledListsLoaded = false;
  bool _inputsLoading = false;

  Future<void> start() async {
    await _loadSettings();
    unawaited(refresh());
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  // ---------------------------------------------------------- settings
  Future<void> _loadSettings() async {
    final p = await SharedPreferences.getInstance();
    cfg.pcInput = p.getString('pcInput') ?? cfg.pcInput;
    cfg.miInput = p.getString('miInput') ?? cfg.miInput;
    cfg.projectorOffByKey =
        p.getBool('projectorOffByKey') ?? cfg.projectorOffByKey;
    cfg.standbyWattsLimit =
        p.getDouble('standbyWattsLimit') ?? cfg.standbyWattsLimit;
    cfg.wakeFadeSeconds = p.getInt('wakeFadeSeconds') ?? cfg.wakeFadeSeconds;
    cfg.shutdownFadeSeconds =
        p.getInt('shutdownFadeSeconds') ?? cfg.shutdownFadeSeconds;
    cfg.shutdownLightPercent =
        p.getInt('shutdownLightPercent') ?? cfg.shutdownLightPercent;
    cfg.shutdownStartPercent =
        p.getInt('shutdownStartPercent') ?? cfg.shutdownStartPercent;
    cfg.denonHost = p.getString('denonHost') ?? cfg.denonHost;
    cfg.projectorHost = p.getString('projectorHost') ?? cfg.projectorHost;
    cfg.wledHost = p.getString('wledHost') ?? cfg.wledHost;
    cfg.pcHost = p.getString('pcHost') ?? cfg.pcHost;
    cfg.pcMac = p.getString('pcMac') ?? cfg.pcMac;
    cfg.avrPlugHost = p.getString('avrPlugHost') ?? cfg.avrPlugHost;
    cfg.gangHost = p.getString('gangHost') ?? cfg.gangHost;
    cfg.bulbHost = p.getString('bulbHost') ?? cfg.bulbHost;
    keepRunning = p.getBool('keepRunning') ?? true;
    tvHost = p.getString('tvHost') ?? '';
    tvPaired = p.getBool('tvPaired') ?? false;
    final mk = p.getStringList('modeKeys');
    if (mk != null && mk.length == 3) modeKeys = mk;
    colourFavourites = p.getStringList('colourFavourites') ?? [];
    lookMode = p.getString('lookMode') ?? 'random';
    lookHistory = p.getStringList('lookHistory') ?? [];
    final lj = p.getString('looks');
    if (lj != null) {
      try {
        looks = [
          for (final e in (jsonDecode(lj) as List))
            Look.fromJson(e as Map<String, dynamic>),
        ];
      } catch (_) {}
    }
    final cached = p.getString('inputsCache');
    if (cached != null) {
      try {
        inputs = [
          for (final e in (jsonDecode(cached) as List))
            DenonInput(e[0] as String, e[1] as String),
        ];
      } catch (_) {}
    }
    _notify();
  }

  Future<void> saveSettings() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('pcInput', cfg.pcInput);
    await p.setString('miInput', cfg.miInput);
    await p.setBool('projectorOffByKey', cfg.projectorOffByKey);
    await p.setDouble('standbyWattsLimit', cfg.standbyWattsLimit);
    await p.setInt('wakeFadeSeconds', cfg.wakeFadeSeconds);
    await p.setInt('shutdownFadeSeconds', cfg.shutdownFadeSeconds);
    await p.setInt('shutdownLightPercent', cfg.shutdownLightPercent);
    await p.setInt('shutdownStartPercent', cfg.shutdownStartPercent);
    await p.setString('denonHost', cfg.denonHost);
    await p.setString('projectorHost', cfg.projectorHost);
    await p.setString('wledHost', cfg.wledHost);
    await p.setString('pcHost', cfg.pcHost);
    await p.setString('pcMac', cfg.pcMac);
    await p.setString('avrPlugHost', cfg.avrPlugHost);
    await p.setString('gangHost', cfg.gangHost);
    await p.setString('bulbHost', cfg.bulbHost);
    await p.setBool('keepRunning', keepRunning);
    await p.setString('tvHost', tvHost);
    await p.setBool('tvPaired', tvPaired);
    await p.setStringList('modeKeys', modeKeys);
    _notify();
  }

  Future<void> saveFavourites() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('colourFavourites', colourFavourites);
    _notify();
  }

  Future<void> saveLooks() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('looks', jsonEncode([for (final l in looks) l.toJson()]));
    await p.setString('lookMode', lookMode);
    await p.setStringList('lookHistory', lookHistory);
    _notify();
  }

  // ------------------------------------------------------------- looks
  /// Chooses tonight's look: random (never last night's, if there is a choice), in order, or the
  /// first selected one. Returns null when no look is selected.
  Look? pickLook({Random? rng}) {
    final on = looks.where((l) => l.on).toList();
    if (on.isEmpty) return null;
    if (lookMode == 'same') return on.first;
    if (lookMode == 'cycle') {
      _cycle = (_cycle + 1) % on.length;
      return on[_cycle];
    }
    var pool = on;
    if (on.length > 1 && lookHistory.isNotEmpty) {
      pool = on.where((l) => l.name != lookHistory.first).toList();
      if (pool.isEmpty) pool = on;
    }
    return pool[(rng ?? Random()).nextInt(pool.length)];
  }

  /// Picks and remembers tonight's look so the dialog and the scene agree.
  Look? prepareTonight() => tonight = pickLook();

  Future<void> previewLook(Look l) => cfg.wled().applyTheme(l.theme);

  // ----------------------------------------------------------- refresh
  /// Starts one poll per device. Returns when every poll has finished or timed out.
  Future<void> refresh() async {
    final jobs = <Future<void>>[
      _poll('pc', 6, _readPc, () {
        pcSeen = SeenVia.none;
        pcAgent = null;
      }),
    ];
    // Every device keeps updating while a scene runs (the Home page used to freeze for the whole scene).
    // Each device is queued per host, so this cannot collide with the scene. The bulb is the one exception
    // while a scene runs: a fade holds its single connection open.
    jobs.addAll([
      _poll('denon', 10, _readDenon, () => denon = null),
      _poll(
        'projector',
        25,
        _readProjector,
        () => projectorInfo = ProjectorInfo(EpsonPower.unknown, const {}),
      ),
      _poll('wled', 8, _readWled, () => wled = null),
      _poll('plug', 14, _readPlug, () {
        avrPlugOn = null;
        avrWatts = null;
      }),
      _poll('gang', 14, _readGang, () {
        stereoOn = null;
        wledPowerOn = null;
      }),
      if (!sceneRunning) _poll('bulb', 16, _readBulb, () => bulb = null),
    ]);
    await Future.wait(jobs);
  }

  /// One guarded poll: no overlap with itself, hard time limit. The old reading is kept until
  /// three reads in a row failed; only then does the tile show "no answer".
  Future<void> _poll(
    String key,
    int timeoutSec,
    Future<void> Function() read,
    void Function() onFail,
  ) async {
    if (_busy[key] == true) return;
    _busy[key] = true;
    try {
      await read().timeout(Duration(seconds: timeoutSec));
      lastOk[key] = DateTime.now();
      _misses[key] = 0;
      if (_down.remove(key)) AppLog.I.add(key, 'answering again');
    } catch (e) {
      final m = (_misses[key] ?? 0) + 1;
      _misses[key] = m;
      if (m >= 3) {
        if (_down.add(key))
          AppLog.I.add(
            key,
            'no answer for 3 reads in a row (${e.toString().split('\n').first})',
          );
        onFail();
      }
    } finally {
      _busy[key] = false;
      _notify();
    }
  }

  Future<void> _readPc() async {
    final r = await Future.wait<Object?>([
      Reach.seen(cfg.pcHost),
      cfg.pcAgent().status(),
    ]);
    pcSeen = r[0] as SeenVia;
    pcAgent = r[1] as PcAgentStatus?;
  }

  // ------------------------------------------------------------ Denon volume
  StreamSubscription<String>? _denonEvents;
  String? _denonEventsHost;
  DateTime _volQuietUntil = DateTime.fromMillisecondsSinceEpoch(0);
  double? _volTarget;
  bool _volPumping = false;
  Timer? _volSettle;

  /// Listens to what the AVR prints (the echo of every change, also from its remote or the Denon
  /// app), so the volume on screen follows the AVR at once instead of waiting for the next poll.
  void _listenDenon() {
    final host = cfg.denonHost;
    if (_denonEventsHost == host) return;
    _denonEvents?.cancel();
    _denonEventsHost = host;
    _denonEvents = cfg.denon().lines.listen(_onDenonLine);
  }

  void _onDenonLine(String l) {
    final d = denon;
    if (d == null) return;
    if (l.startsWith('MVMAX')) {
      final m = DenonAvr.parseVolume(l.substring(5));
      if (m != null) denon = d.copyWith(volumeMax: m);
    } else if (l.startsWith('MV')) {
      final v = DenonAvr.parseVolume(l.substring(2));
      if (v == null) return;
      // While the slider is dragged or a button is being pressed, the screen leads: the echo of an older step
      // must not pull it back. The read after the last press (see _showVolume) puts the AVR's real value on screen.
      if (_volTarget != null ||
          _volPumping ||
          DateTime.now().isBefore(_volQuietUntil)) {
        return;
      }
      denon = d.copyWith(volume: v);
    } else if (l.startsWith('MU') && (l == 'MUON' || l == 'MUOFF')) {
      denon = d.copyWith(mute: l == 'MUON');
    } else if (l == 'PWON' || l == 'PWSTANDBY') {
      denon = d.copyWith(power: l.substring(2));
    } else {
      return;
    }
    _notify();
  }

  void _showVolume(double raw) {
    final d = denon;
    if (d == null) return;
    denon = d.copyWith(volume: raw);
    _volQuietUntil = DateTime.now().add(const Duration(milliseconds: 1500));
    _volSettle?.cancel();
    _volSettle = Timer(
      const Duration(milliseconds: 1600),
      () => unawaited(_readNow('denon')),
    );
    _notify();
  }

  /// The slider while it is dragged: the screen follows the finger at once and the AVR gets the latest
  /// value about every 70 ms (older values in between are skipped, never queued).
  void volumeLive(double db) {
    _volTarget = db;
    _showVolume(db + denonZeroDb);
    unawaited(_pumpVolume());
  }

  Future<void> _pumpVolume() async {
    if (_volPumping) return;
    _volPumping = true;
    try {
      while (_volTarget != null) {
        final t = _volTarget!;
        _volTarget = null;
        await cfg.denon().setVolumeDb(t);
        await Future<void>.delayed(const Duration(milliseconds: 70));
      }
    } catch (e) {
      AppLog.I.add('denon', 'volume failed: $e');
    } finally {
      _volPumping = false;
    }
  }

  /// The finger left the slider: the exact final value is sent and logged once.
  void volumeLiveEnd(double db) {
    _volTarget = db;
    _showVolume(db + denonZeroDb);
    AppLog.I.add('denon', 'volume ${db.toStringAsFixed(1)} dB');
    unawaited(_pumpVolume());
  }

  /// One 0.5 dB step: the screen moves at once, the AVR's echo corrects it if its step differs.
  void volumeStep(int direction) {
    final d = denon;
    final v = d?.volume;
    if (d == null || v == null) return;
    final top = (d.volumeMax ?? denonZeroDb).clamp(0.0, denonZeroDb);
    final next = (v + 0.5 * direction).clamp(0.0, top);
    if (next == v) return;
    _showVolume(next);
    final avr = cfg.denon();
    unawaited(
      (direction > 0 ? avr.volumeUp() : avr.volumeDown()).catchError((Object e) {
        AppLog.I.add('denon', 'volume step failed: $e');
      }),
    );
  }

  Future<void> _readDenon() async {
    _listenDenon();
    final d = await cfg.denon().tryQuery();
    if (d == null || d.power == null) {
      denonDownSince ??= DateTime.now();
      throw StateError('Denon silent');
    }
    var next = d.fillFrom(denon);
    // A reading that started before the last volume press can still carry the old level: keep the newer one.
    final shown = denon?.volume;
    if (DateTime.now().isBefore(_volQuietUntil) && shown != null) {
      next = next.copyWith(volume: shown);
    }
    denon = next;
    denonDownSince = null;
    if (!inputsFromAvr || inputs.isEmpty) unawaited(loadInputs());
  }

  Future<void> _readProjector() async {
    final i = await cfg.projector().info();
    if (i.power == EpsonPower.unknown) throw StateError('Projector unreadable');
    projectorInfo = i;
  }

  Future<void> _readWled() async {
    wled = await cfg.wled().state();
    if (!_wledListsLoaded) unawaited(loadWledLists());
  }

  Future<void> _readPlug() async {
    final d = await cfg.avrPlug().status();
    avrPlugOn = d['${HomeConfig.plugSwitchDp}'] as bool?;
    final w = d['${HomeConfig.plugPowerDp}'];
    avrWatts = w is num ? w / 10.0 : null;
  }

  Future<void> _readGang() async {
    final d = await cfg.gang().status();
    stereoOn = d['${HomeConfig.gangStereo}'] as bool?;
    wledPowerOn = d['${HomeConfig.gangWled}'] as bool?;
  }

  Future<void> _readBulb() async {
    Map<String, dynamic> d;
    try {
      d = await cfg.bulb().status();
    } catch (_) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      d = await cfg.bulb().status();
    }
    bulb = BulbReading(
      on: d['${HomeConfig.bulbSwitchDp}'] == true,
      brightness: (d['${HomeConfig.bulbBrightDp}'] as num?)?.toInt() ?? 1000,
      colourMode: d['${HomeConfig.bulbModeDp}'] == 'colour',
      colourHex: d['${HomeConfig.bulbColourDp}'] as String?,
    );
    bulbTemp = (d['${HomeConfig.bulbTempDp}'] as num?)?.toInt();
  }

  /// Reads one device now, ignoring the poll guard (used to confirm a switch).
  Future<void> _readNow(String key) async {
    try {
      switch (key) {
        case 'plug':
          await _readPlug();
        case 'gang':
          await _readGang();
        case 'bulb':
          await _readBulb();
        case 'denon':
          await _readDenon();
        case 'wled':
          await _readWled();
        case 'projector':
          await _readProjector();
        case 'pc':
          await _readPc();
      }
      lastOk[key] = DateTime.now();
      _misses[key] = 0;
      _notify();
    } catch (_) {}
  }

  /// Writes to a device, then reads it back until [matches] says the change took (up to 9 s).
  /// Returns true when the device confirmed. The UI shows a spinner for the whole time.
  Future<bool> confirmSwitch(
    String key,
    String what,
    Future<void> Function() write,
    bool Function() matches,
  ) async {
    try {
      await AppLog.I.timed(key, what, write);
    } catch (e) {
      log.add(SceneLogEntry(LogLevel.error, '$what failed: $e'));
      _notify();
      return false;
    }
    final end = DateTime.now().add(const Duration(seconds: 9));
    while (DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await _readNow(key);
      if (matches()) {
        AppLog.I.add(key, '$what confirmed by the device');
        return true;
      }
    }
    AppLog.I.add(key, '$what NOT confirmed within 9 s');
    return false;
  }

  /// Reads the input list from the AVR itself (names as set on the AVR) and caches it.
  Future<void> loadInputs() async {
    if (_inputsLoading) return;
    _inputsLoading = true;
    try {
      final i = await cfg.denon().inputs();
      if (i.isNotEmpty) {
        inputs = i;
        inputsFromAvr = true;
        final p = await SharedPreferences.getInstance();
        await p.setString(
          'inputsCache',
          jsonEncode([
            for (final e in i) [e.code, e.label],
          ]),
        );
        AppLog.I.add(
          'denon',
          'inputs read from the AVR: ${i.map((e) => '${e.code}=${e.label}').join(', ')}',
        );
      }
    } catch (_) {
    } finally {
      _inputsLoading = false;
      _notify();
    }
  }

  Future<void> loadWledLists() async {
    _wledListsLoaded = true;
    try {
      final w = cfg.wled();
      wledEffects = await w.effects();
      wledPalettes = await w.palettes();
      wledPresets = await w.presets();
    } catch (_) {
      _wledListsLoaded = false;
    }
    _notify();
  }

  /// Seconds since [key] last answered, or null if it never has.
  int? ageOf(String key) => lastOk[key] == null
      ? null
      : DateTime.now().difference(lastOk[key]!).inSeconds;

  // ------------------------------------------------------------ actions
  /// Runs a quick action, reports the failure, then refreshes.
  Future<String?> act(String what, Future<void> Function() f) async {
    try {
      await AppLog.I.timed('action', what, f);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      unawaited(refresh());
      return null;
    } catch (e) {
      final msg = '$what failed: $e';
      log.add(SceneLogEntry(LogLevel.error, msg));
      _notify();
      return msg;
    }
  }

  /// Fire-and-forget style action for buttons that must feel instant (remote keys).
  Future<String?> quick(String what, Future<void> Function() f) async {
    try {
      await AppLog.I.timed('key', what, f);
      return null;
    } catch (e) {
      return '$what failed: $e';
    }
  }

  Future<EpsonResult> projectorOn() async {
    final r = await cfg.projector().turnOn();
    AppLog.I.add('projector', 'turn on: ${r.message}');
    unawaited(refresh());
    return r;
  }

  Future<EpsonResult> projectorOffNow() async {
    final r = await cfg.projector().turnOff();
    AppLog.I.add('projector', 'turn off: ${r.message}');
    unawaited(refresh());
    return r;
  }

  // ------------------------------------------------------------------ Mi box
  Future<TvPairing> tvStartPairing() {
    _tv?.close();
    _tv = null;
    return TvPairing.start(tvHost);
  }

  Future<void> tvFinishPairing(TvPairing p, String code) async {
    await p.finish(code);
    tvPaired = true;
    await saveSettings();
  }

  Future<void> tvKey(int code) {
    final t = _tv;
    if (t == null || t.host != tvHost) {
      _tv?.close();
      _tv = TvRemote(tvHost);
    }
    return _tv!.sendKey(code);
  }

  /// The single power button: wakes the box if it is asleep, otherwise puts it to sleep.
  Future<String> tvPower({Future<bool> Function()? confirmSleep}) {
    final t = _tv;
    if (t == null || t.host != tvHost) {
      _tv?.close();
      _tv = TvRemote(tvHost);
    }
    return _tv!.power(confirmSleep: confirmSleep);
  }

  Future<void> tvForget() async {
    tvPaired = false;
    _tv?.close();
    _tv = null;
    await saveSettings();
  }

  // -------------------------------------------------------------- scenes
  /// Reads the devices a scene step has just touched, so the Home page shows the new state at once
  /// instead of waiting for the next 5 s poll.
  /// The bulb cannot be polled during a fade (the fade holds its single connection), so while a scene runs
  /// the room light tile follows what the scene says it is doing. The next real read corrects it.
  void _bulbFromScene(String text) {
    final s = text.toLowerCase();
    final pct = int.tryParse(
      RegExp(r'(d+)%').allMatches(s).lastOrNull?.group(1) ?? '',
    );
    if (s.startsWith('bringing the room light up') ||
        s.startsWith('fading the room light out')) {
      bulb = BulbReading(
        on: true,
        brightness: bulb?.brightness ?? 500,
        colourMode: false,
      );
    } else if (s == 'room light off') {
      bulb = BulbReading(
        on: false,
        brightness: bulb?.brightness ?? 500,
        colourMode: false,
      );
    } else if (s.startsWith('room light at ') && pct != null) {
      bulb = BulbReading(on: true, brightness: pct * 10, colourMode: false);
    }
  }

  void _nudge(String text) {
    final s = text.toLowerCase();
    if (s.contains('plug')) unawaited(_readNow('plug'));
    if (s.contains('wled')) {
      unawaited(_readNow('gang'));
      unawaited(_readNow('wled'));
    }
    if (s.contains('projector')) unawaited(_readNow('projector'));
    if (s.contains('denon') || s.contains('input') || s.contains('standby'))
      unawaited(_readNow('denon'));
    if (s.contains('pc ')) unawaited(_readNow('pc'));
  }

  Future<SceneResult?> runScene(String name, {bool withPc = true}) async {
    if (sceneRunning) return null;
    sceneRunning = true;
    sceneName = name;
    log.clear();
    final token = _cancel = CancelToken();
    _notify();
    await WakelockPlus.enable();
    final look = name == 'Shutdown' ? (tonight ?? prepareTonight()) : null;
    AppLog.I.add(
      'scene',
      '$name started (PC ${withPc ? 'yes' : 'no'}${look == null ? '' : ', look ${look.name}'})',
    );
    final runner = SceneRunner(cfg, GuardedDevices(RealDevices(cfg), token), (
      level,
      text,
    ) {
      log.add(SceneLogEntry(level, text));
      AppLog.I.add('scene', '${level.name.toUpperCase()} $text');
      _bulbFromScene(text);
      if (level == LogLevel.ok) _nudge(text);
      _notify();
    }, token);
    SceneResult? result;
    try {
      switch (name) {
        case 'Wake':
          result = await runner.wake(withPc: withPc);
        case 'Shutdown':
          result = await runner.shutdown(withPc: withPc, look: look?.theme);
          if (look != null) {
            lookHistory = [look.name, ...lookHistory].take(3).toList();
            tonight = null;
            unawaited(saveLooks());
          }
        default:
          result = await runner.powerCycleAvr();
      }
    } finally {
      sceneRunning = false;
      await WakelockPlus.disable();
      AppLog.I.add(
        'scene',
        '$name ended (ok=${result?.ok}, warnings=${result?.warnings})',
      );
      _notify();
      // Refresh now and again shortly after: devices that just changed (WLED boot, plug) settle a moment later.
      unawaited(refresh());
      Timer(const Duration(seconds: 3), () => unawaited(refresh()));
      Timer(const Duration(seconds: 10), () => unawaited(refresh()));
    }
    return result;
  }

  void cancelScene() {
    AppLog.I.add('scene', 'Stop pressed');
    _cancel?.cancel();
  }
}
