/// What a scene needs from the home. [RealDevices] talks to the hardware; [GuardedDevices] adds a
/// time limit to every call and lets Stop abandon a call that is still waiting; tests use a fake
/// with a virtual clock so every flow can be replayed in milliseconds.
library;

import 'dart:async';

import '../config/devices.dart';
import '../drivers/denon.dart';
import '../drivers/epson.dart';
import '../drivers/tuya.dart';
import '../drivers/tv_remote.dart';
import '../drivers/wled.dart';
import '../drivers/wol.dart';
import 'app_log.dart';
import 'cancel.dart';

class BulbReading {
  BulbReading({
    required this.on,
    required this.brightness,
    required this.colourMode,
    this.colourHex,
  });
  final bool on;
  final int brightness; // 10..1000 (white mode)
  final bool colourMode;
  final String? colourHex; // hhhhssssvvvv
}

abstract class SceneDevices {
  // AVR plug (Wipro)
  Future<bool?> plugIsOn(); // null = cannot read
  Future<double?> plugWatts();
  Future<void> plugSet(
    bool on,
  ); // verified by readback, throws if it did not take

  // Denon
  Future<DenonState?> denon(); // null = does not answer
  Future<List<DenonInput>> denonInputs();
  Future<void> denonPower(bool on);
  Future<void> denonInput(String code);
  Future<void> denonZone2Off();

  // Projector (never presses anything except in projectorOff)
  Future<EpsonPower> projectorPower();
  Future<EpsonResult> projectorOff();
  Future<EpsonResult>
  projectorOn(); // one checked power press, only when the status says it is off

  // PC
  Future<bool> pcUp();
  Future<bool?> pcLocked(); // null = agent not answering
  Future<void> pcWol();
  Future<bool> pcShutdown(); // through the PC helper; true when it accepted

  // Mi box (Android TV). Short status words; "cannot reach" is a word, not an exception.
  Future<String> miWake(); // wake | already on | unpaired | no answer

  // Lights
  Future<BulbReading?> bulbStatus();
  Future<void> bulbSet(Map<String, Object?> dps);
  Future<void> bulbRelease(); // closes the connection kept open during a fade
  Future<void> wledChannel(bool on);
  Future<bool> wledReady();
  Future<void> wledLook(WledTheme look);
  Future<bool> wledFadeOut(int seconds); // false: already off or not answering

  // Time (virtual in tests)
  Future<void> sleep(Duration d);
  DateTime now();
}

class RealDevices implements SceneDevices {
  RealDevices(this.cfg);
  final HomeConfig cfg;

  @override
  Future<bool?> plugIsOn() async {
    try {
      return (await cfg.avrPlug().status())['${HomeConfig.plugSwitchDp}']
          as bool?;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<double?> plugWatts() async {
    try {
      final raw = (await cfg.avrPlug().status())['${HomeConfig.plugPowerDp}'];
      return raw is num ? raw / 10.0 : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> plugSet(bool on) =>
      cfg.avrPlug().setSwitch(on, dp: HomeConfig.plugSwitchDp);

  @override
  Future<DenonState?> denon() => cfg.denon().tryQuery();

  @override
  Future<List<DenonInput>> denonInputs() async {
    try {
      return await cfg.denon().inputs();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> denonPower(bool on) =>
      on ? cfg.denon().powerOn() : cfg.denon().standby();

  @override
  Future<void> denonInput(String code) => cfg.denon().selectInput(code);

  @override
  Future<void> denonZone2Off() => cfg.denon().zone2Off();

  @override
  Future<EpsonPower> projectorPower() => cfg.projector().power();

  @override
  Future<EpsonResult> projectorOff() => cfg.projector().turnOff();

  @override
  Future<EpsonResult> projectorOn() => cfg.projector().turnOn();

  @override
  Future<bool> pcUp() async {
    if (await cfg.pcAgent().status() != null) return true;
    return await Reach.seen(cfg.pcHost) != SeenVia.none;
  }

  @override
  Future<bool?> pcLocked() async => (await cfg.pcAgent().status())?.locked;

  @override
  Future<void> pcWol() => WakeOnLan.send(cfg.pcMac, broadcast: cfg.broadcast);

  @override
  Future<bool> pcShutdown() => cfg.pcAgent().shutdown();

  @override
  Future<String> miWake() async {
    if (!cfg.tvPaired || cfg.tvHost.isEmpty) return 'unpaired';
    final tv = TvRemote(cfg.tvHost);
    try {
      return await tv.wakeIfAsleep();
    } catch (_) {
      return 'no answer';
    } finally {
      await tv.close();
    }
  }

  @override
  Future<BulbReading?> bulbStatus() async {
    // The bulb often refuses the first connection after being idle, then answers at once.
    for (var attempt = 0; attempt < 3; attempt++) {
      final r = await _readBulbOnce();
      if (r != null) return r;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return null;
  }

  Future<BulbReading?> _readBulbOnce() async {
    try {
      final d = await cfg.bulb().status();
      return BulbReading(
        on: d['${HomeConfig.bulbSwitchDp}'] == true,
        brightness: (d['${HomeConfig.bulbBrightDp}'] as num?)?.toInt() ?? 1000,
        colourMode: d['${HomeConfig.bulbModeDp}'] == 'colour',
        colourHex: d['${HomeConfig.bulbColourDp}'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  // The bulb accepts very few connections, so a fade keeps one open instead of reconnecting per step.
  TuyaSession? _bulbSession;

  @override
  Future<void> bulbSet(Map<String, Object?> dps) async {
    Object? last;
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        _bulbSession ??= await TuyaSession.open(cfg.bulb().config);
        await _bulbSession!.setDps(Map<String, dynamic>.of(dps));
        return;
      } catch (e) {
        last = e;
        await bulbRelease();
        await Future<void>.delayed(Duration(milliseconds: 800 * (attempt + 1)));
      }
    }
    throw last!;
  }

  @override
  Future<void> bulbRelease() async {
    final s = _bulbSession;
    _bulbSession = null;
    try {
      await s?.close();
    } catch (_) {}
  }

  @override
  Future<void> wledChannel(bool on) =>
      cfg.gang().setSwitch(on, dp: HomeConfig.gangWled);

  @override
  Future<bool> wledReady() => cfg.wled().reachable();

  @override
  Future<void> wledLook(WledTheme look) => cfg.wled().applyTheme(look);

  @override
  Future<bool> wledFadeOut(int seconds) async {
    try {
      return await cfg.wled().fadeOut(seconds);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> sleep(Duration d) => Future<void>.delayed(d);

  @override
  DateTime now() => DateTime.now();
}

/// Wraps another [SceneDevices]:
///  * every call gets a time limit, so a device that never answers cannot stall a scene;
///  * every call races against Stop, so pressing Stop ends a waiting call at once;
///  * every call and its timing is written to the Settings log.
/// Reads that time out return "no answer" (null/false/unknown); writes throw.
class GuardedDevices implements SceneDevices {
  GuardedDevices(this.inner, this.cancel, {this.scale = 1.0});
  final SceneDevices inner;
  final CancelToken cancel;

  /// Multiplies every time limit (tests use a small value).
  final double scale;

  Future<T> _g<T>(
    String tag,
    String what,
    int seconds,
    Future<T> Function() f, {
    T Function()? onTimeout,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final r = await cancel.race(
        f().timeout(Duration(milliseconds: (seconds * 1000 * scale).round())),
      );
      AppLog.I.add(tag, '$what ok (${sw.elapsedMilliseconds} ms)');
      return r;
    } on SceneCancelled {
      AppLog.I.add(
        tag,
        '$what abandoned: Stop pressed after ${sw.elapsedMilliseconds} ms',
      );
      rethrow;
    } on TimeoutException {
      AppLog.I.add(tag, '$what TIMED OUT after ${sw.elapsedMilliseconds} ms');
      if (onTimeout != null) return onTimeout();
      throw TimeoutException('$what timed out');
    } catch (e) {
      AppLog.I.add(
        tag,
        '$what FAILED after ${sw.elapsedMilliseconds} ms: ${e.toString().split('\n').first}',
      );
      rethrow;
    }
  }

  @override
  Future<bool?> plugIsOn() =>
      _g('plug', 'read switch', 20, inner.plugIsOn, onTimeout: () => null);

  @override
  Future<double?> plugWatts() =>
      _g('plug', 'read watts', 20, inner.plugWatts, onTimeout: () => null);

  @override
  Future<void> plugSet(bool on) =>
      _g('plug', 'set ${on ? 'on' : 'off'}', 25, () => inner.plugSet(on));

  @override
  Future<DenonState?> denon() =>
      _g('denon', 'status', 12, inner.denon, onTimeout: () => null);

  @override
  Future<List<DenonInput>> denonInputs() => _g(
    'denon',
    'read inputs',
    15,
    inner.denonInputs,
    onTimeout: () => const [],
  );

  @override
  Future<void> denonPower(bool on) =>
      _g('denon', on ? 'PWON' : 'PWSTANDBY', 20, () => inner.denonPower(on));

  @override
  Future<void> denonInput(String code) =>
      _g('denon', 'input $code', 20, () => inner.denonInput(code));

  @override
  Future<void> denonZone2Off() =>
      _g('denon', 'zone 2 off', 20, inner.denonZone2Off);

  @override
  Future<EpsonPower> projectorPower() => _g(
    'projector',
    'read status',
    25,
    inner.projectorPower,
    onTimeout: () => EpsonPower.unknown,
  );

  @override
  Future<EpsonResult> projectorOff() =>
      _g('projector', 'turn off (checked)', 120, inner.projectorOff);

  @override
  Future<EpsonResult> projectorOn() =>
      _g('projector', 'turn on (checked)', 120, inner.projectorOn);

  @override
  Future<bool> pcUp() =>
      _g('pc', 'is it up', 12, inner.pcUp, onTimeout: () => false);

  @override
  Future<bool?> pcLocked() =>
      _g('pc', 'lock state', 8, inner.pcLocked, onTimeout: () => null);

  @override
  Future<void> pcWol() => _g('pc', 'Wake-on-LAN', 8, inner.pcWol);

  @override
  Future<bool> pcShutdown() => _g(
    'pc',
    'shutdown request',
    10,
    inner.pcShutdown,
    onTimeout: () => false,
  );

  @override
  @override
  Future<String> miWake() => _g(
    'mi',
    'wake if asleep',
    20,
    inner.miWake,
    onTimeout: () => 'no answer',
  );

  @override
  Future<BulbReading?> bulbStatus() =>
      _g('bulb', 'read status', 25, inner.bulbStatus, onTimeout: () => null);

  @override
  Future<void> bulbSet(Map<String, Object?> dps) =>
      _g('bulb', 'set $dps', 30, () => inner.bulbSet(dps));

  @override
  Future<void> bulbRelease() => inner.bulbRelease();

  @override
  Future<void> wledChannel(bool on) => _g(
    'wled',
    'power channel ${on ? 'on' : 'off'}',
    25,
    () => inner.wledChannel(on),
  );

  @override
  Future<bool> wledReady() =>
      _g('wled', 'reachable', 10, inner.wledReady, onTimeout: () => false);

  @override
  Future<void> wledLook(WledTheme look) =>
      _g('wled', 'look ${look.name}', 15, () => inner.wledLook(look));

  @override
  Future<bool> wledFadeOut(int seconds) => _g(
    'wled',
    'fade out over ${seconds}s',
    seconds + 40,
    () => inner.wledFadeOut(seconds),
    onTimeout: () => false,
  );

  @override
  Future<void> sleep(Duration d) => inner.sleep(d);

  @override
  DateTime now() => inner.now();
}
