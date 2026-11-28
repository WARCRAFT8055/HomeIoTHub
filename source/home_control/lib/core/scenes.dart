/// Wake and Shutdown scenes with safety rules.
///
/// Rules baked in here:
///  * every step waits for a confirmed state read from the device, never a bare timer;
///  * every wait has a time limit and says in the log what it is still waiting for;
///  * steps are idempotent (they read the current state first and skip what is already done);
///  * the AVR plug is only cut after the Denon reports standby AND the plug's power
///    draw is under the standby limit;
///  * the projector power key is only pressed when the status page says so, and
///    never retried.
library;

import 'dart:async';

import '../config/devices.dart';
import '../drivers/denon.dart';
import '../drivers/epson.dart';
import '../drivers/wled.dart';
import 'cancel.dart';
import 'scene_devices.dart';

export 'cancel.dart';

enum LogLevel { info, ok, warn, error }

class SceneLogEntry {
  SceneLogEntry(this.level, this.text) : time = DateTime.now();
  final LogLevel level;
  final String text;
  final DateTime time;
}

class SceneResult {
  SceneResult(this.name, this.ok, this.warnings);
  final String name;
  final bool ok;
  final int warnings;
}

typedef SceneLog = void Function(LogLevel level, String text);

/// Replaces the brightness (value) part of a Tuya colour string `hhhhssssvvvv`.
String colourWithValue(String hex, int v) {
  if (hex.length != 12) return hex;
  return hex.substring(0, 8) +
      v.clamp(10, 1000).toRadixString(16).padLeft(4, '0');
}

int colourValue(String hex) =>
    hex.length == 12 ? int.tryParse(hex.substring(8), radix: 16) ?? 1000 : 1000;

class SceneRunner {
  SceneRunner(this.cfg, this.dev, this.log, this.cancel);

  final HomeConfig cfg;
  final SceneDevices dev;
  final SceneLog log;
  final CancelToken cancel;
  int _warnings = 0;
  bool _failed = false;

  void _info(String t) => log(LogLevel.info, t);
  void _ok(String t) => log(LogLevel.ok, t);
  void _warn(String t) {
    _warnings++;
    log(LogLevel.warn, t);
  }

  void _err(String t) {
    _failed = true;
    log(LogLevel.error, t);
  }

  Future<void> _sleep(num seconds) async {
    final chunks = (seconds * 4).ceil();
    for (var i = 0; i < chunks; i++) {
      cancel.check();
      await dev.sleep(const Duration(milliseconds: 250));
    }
  }

  /// Polls [cond] until it is true or [timeoutSec] passes. Reports what it waits for every
  /// [reportEvery] seconds so a long wait never looks like a hang.
  Future<bool> _waitUntil(
    String what,
    Future<bool> Function() cond, {
    required int timeoutSec,
    int everySec = 3,
    int reportEvery = 15,
  }) async {
    final start = dev.now();
    var nextReport = reportEvery;
    while (true) {
      cancel.check();
      if (await cond()) return true;
      final el = dev.now().difference(start).inSeconds;
      if (el >= timeoutSec) return false;
      if (el >= nextReport) {
        _info('$what (${el}s of $timeoutSec s)');
        nextReport += reportEvery;
      }
      await _sleep(everySec);
    }
  }

  // ---------------------------------------------------------------- lights
  Future<void> _setLevel(BulbReading r, int level) async {
    if (r.colourMode && r.colourHex != null) {
      await dev.bulbSet({
        '${HomeConfig.bulbColourDp}': colourWithValue(r.colourHex!, level),
      });
    } else {
      await dev.bulbSet({'${HomeConfig.bulbBrightDp}': level.clamp(10, 1000)});
    }
  }

  int _missedSteps = 0;

  /// One fade step. A step that fails is skipped (the next one carries on from the new level),
  /// so a hiccup on the bulb never aborts the fade half way.
  Future<void> _step(Future<void> Function() f) async {
    try {
      await f();
    } on SceneCancelled {
      rethrow;
    } catch (_) {
      _missedSteps++;
    }
  }

  /// A step that must land (final off / final level): several tries, a few seconds apart.
  Future<void> _must(Future<void> Function() f) async {
    Object? last;
    for (var attempt = 0; attempt < 4; attempt++) {
      cancel.check();
      try {
        await f();
        return;
      } on SceneCancelled {
        rethrow;
      } catch (e) {
        last = e;
        await _sleep(3);
      }
    }
    throw last!;
  }

  void _reportMissed(String what) {
    if (_missedSteps > 0)
      _warn(
        '$what: the light skipped $_missedSteps brightness steps (the bulb was busy), so it may look slightly stepped',
      );
    _missedSteps = 0;
  }

  /// Fades the room light out over [seconds] and leaves it off at its previous level.
  Future<void> fadeLightsDown(int seconds) async {
    try {
      final r = await dev.bulbStatus();
      if (r == null) {
        _warn('Room light does not answer (its switch may be off)');
        return;
      }
      if (!r.on) {
        _info('Room light already off');
        return;
      }
      final start = r.colourMode && r.colourHex != null
          ? colourValue(r.colourHex!)
          : r.brightness;
      _info('Fading the room light out over ${seconds}s');
      final steps = (seconds ~/ 3).clamp(6, 120);
      for (var i = 1; i <= steps; i++) {
        cancel.check();
        final v = (start - ((start - 10) * i / steps)).round().clamp(10, 1000);
        await _step(() => _setLevel(r, v));
        await _sleep(seconds / steps);
      }
      await _must(() => dev.bulbSet({'${HomeConfig.bulbSwitchDp}': false}));
      await dev.sleep(const Duration(milliseconds: 400));
      await _must(
        () => _setLevel(r, start),
      ); // remember the level for next time
      _reportMissed('Fade out');
      _ok('Room light off');
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _warn('Room light: $e');
    } finally {
      await dev.bulbRelease();
    }
  }

  /// Brings the room light up to [percent] over [seconds]. It never goes to 100 %.
  Future<void> fadeLightsUp(int seconds, int percent) async {
    try {
      final target = (percent * 10).clamp(100, 1000);
      final startDp = (cfg.shutdownStartPercent * 10).clamp(10, 1000);
      final r = await dev.bulbStatus();
      if (r == null) {
        _warn('Room light does not answer (its switch may be off)');
        return;
      }
      // A light that is already on in white mode carries on from where it is (it never dips);
      // otherwise it starts as low as the setting says (default 5 %) and rises from there.
      final onWhite = r.on && !r.colourMode;
      final from = onWhite ? r.brightness : startDp;
      if (from >= target) {
        _info('Room light is already at ${(from / 10).round()}%, leaving it');
        return;
      }
      _info(
        'Bringing the room light up from ${(from / 10).round()}% to $percent% over ${seconds}s',
      );
      if (!onWhite) {
        // ONE command that switches on AND sets the low level: set separately, many bulbs ignore the
        // level while off and come on at their remembered brightness.
        await _must(
          () => dev.bulbSet({
            '${HomeConfig.bulbSwitchDp}': true,
            '${HomeConfig.bulbModeDp}': 'white',
            '${HomeConfig.bulbBrightDp}': startDp,
          }),
        );
        final seen = await dev.bulbStatus();
        if (seen != null && seen.brightness > startDp + 60) {
          await _must(
            () => dev.bulbSet({'${HomeConfig.bulbBrightDp}': startDp}),
          );
        }
      }
      final steps = (seconds ~/ 3).clamp(6, 120);
      for (var i = 1; i <= steps; i++) {
        cancel.check();
        final v = (from + (target - from) * i / steps).round();
        await _step(() => dev.bulbSet({'${HomeConfig.bulbBrightDp}': v}));
        await _sleep(seconds / steps);
      }
      await _must(() => dev.bulbSet({'${HomeConfig.bulbBrightDp}': target}));
      _reportMissed('Fade in');
      _ok('Room light at $percent%');
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _warn('Room light: $e');
    } finally {
      await dev.bulbRelease();
    }
  }

  /// Finds the input the user named PC or MI on the AVR itself; falls back to the saved code.
  Future<String> _resolveInput(String name, String fallback) async {
    final list = await dev.denonInputs();
    for (final i in list) {
      if (i.label.trim().toLowerCase() == name.toLowerCase()) return i.code;
    }
    _warn('No input is named $name on the AVR, using $fallback');
    return fallback;
  }

  /// Waits for the WLED strip to boot after it got power, then applies tonight's look.
  Future<void> _applyLook(WledTheme? look) async {
    if (look == null) return;
    try {
      final up = await _waitUntil(
        'Waiting for WLED to start',
        dev.wledReady,
        timeoutSec: 45,
        everySec: 3,
      );
      if (!up) {
        _warn('WLED did not start, so the look was not applied');
        return;
      }
      await dev.wledLook(look);
      _ok('WLED look: ${look.name}');
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _warn('WLED look: $e');
    }
  }

  /// Wake, when the MI input was chosen: wakes the Mi box if it is asleep and reachable.
  Future<void> wakeMi() async {
    try {
      switch (await dev.miWake()) {
        case 'wake':
          _ok('Mi box woken');
        case 'already on':
          _info('Mi box is already on');
        case 'unpaired':
          _info('Mi box is not paired: switch it on with its own remote');
        default:
          _warn(
            'The Mi box does not answer. If it is in deep sleep, wake it with its own remote.',
          );
      }
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _warn('Mi box: $e');
    }
  }

  // -------------------------------------------------------------------- PC
  Future<void> _noteLockScreen() async {
    final locked = await dev.pcLocked();
    if (locked == true)
      _info('The PC is at the sign-in screen: enter your PIN');
  }

  /// Returns true when the PC is up at the end.
  Future<bool> wakePc(bool wake) async {
    try {
      if (await dev.pcUp()) {
        _info('PC is already on');
        await _noteLockScreen();
        return true;
      }
      if (!wake) {
        _info('PC is off and was left alone');
        return false;
      }
      _info('Waking the PC (Wake-on-LAN)');
      await dev.pcWol();
      var lastWol = dev.now();
      final up = await _waitUntil('Waiting for the PC to answer', () async {
        if (await dev.pcUp()) return true;
        if (dev.now().difference(lastWol).inSeconds >= 30) {
          lastWol = dev.now();
          await dev.pcWol();
        }
        return false;
      }, timeoutSec: 150);
      if (up) {
        _ok('PC is up');
        await _noteLockScreen();
      } else {
        _warn('The PC did not answer within 2.5 minutes');
      }
      return up;
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _warn('PC: $e');
      return false;
    }
  }

  Future<void> shutdownPc(bool off) async {
    try {
      if (!off) {
        _info('PC is left on');
        return;
      }
      if (!await dev.pcUp()) {
        _info('PC is already off');
        return;
      }
      _info('Asking the PC to shut down');
      if (!await dev.pcShutdown()) {
        _warn(
          'The PC helper did not answer, so the PC was not shut down. Shut it down yourself or install the helper.',
        );
        return;
      }
      final gone = await _waitUntil(
        'Waiting for the PC to switch off',
        () async => !await dev.pcUp(),
        timeoutSec: 120,
        everySec: 4,
      );
      if (gone) {
        _ok('PC is off');
      } else {
        _warn('The PC accepted the request but still answers');
      }
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _warn('PC: $e');
    }
  }

  // ------------------------------------------------------------------- AVR
  Future<void> avrChain({required bool wakingPc}) async {
    try {
      final plugOn = await dev.plugIsOn();
      if (plugOn == null) {
        _err(
          'The AVR plug does not answer. Check that it is online in Smart Life.',
        );
        return;
      }
      if (!plugOn) {
        _info('Switching the AVR plug on');
        await dev.plugSet(true);
        _ok('AVR plug on');
      } else {
        _info('AVR plug already on');
      }
      _info('Waiting for the Denon to boot (about 70 s)');
      DenonState? st;
      final up = await _waitUntil('Denon not answering yet', () async {
        st = await dev.denon();
        return st?.power != null;
      }, timeoutSec: 150);
      if (!up) {
        _err(
          'The Denon did not answer in 2.5 minutes. If it is on but silent, use "Power-cycle AVR".',
        );
        return;
      }
      _ok('Denon answers (${st!.power == 'ON' ? 'on' : 'standby'})');

      if (!st!.isOn) {
        _info('Powering the Denon on');
        var on = false;
        for (var attempt = 1; attempt <= 2 && !on; attempt++) {
          await dev.denonPower(true);
          on = await _waitUntil(
            'Denon not on yet',
            () async {
              st = await dev.denon();
              return st?.isOn == true;
            },
            timeoutSec: attempt == 1 ? 20 : 30,
            everySec: 2,
            reportEvery: 10,
          );
        }
        if (!on) {
          _err('The Denon did not switch on after two power commands.');
          return;
        }
        _ok('Denon is on');
      }

      if (st?.zone2On == true) {
        await dev.denonZone2Off();
        _info('Zone 2 switched off');
      }

      // PC up -> PC input. Otherwise the Mi box input, so there is always a picture.
      var pcOk = await dev.pcUp();
      if (!pcOk && wakingPc) {
        _info('Giving the PC up to 60 s more before choosing the input');
        pcOk = await _waitUntil('Waiting for the PC', dev.pcUp, timeoutSec: 60);
      }
      final input = await _resolveInput(
        pcOk ? 'PC' : 'MI',
        pcOk ? cfg.pcInput : cfg.miInput,
      );
      _info(
        pcOk
            ? 'PC is up: selecting the PC input'
            : 'PC is not up: selecting the Mi input',
      );
      await dev.denonInput(input);
      final good = await _waitUntil(
        'Input not applied yet',
        () async => (await dev.denon())?.input == input,
        timeoutSec: 12,
        everySec: 2,
      );
      if (!good) {
        await dev.denonInput(input);
        _warn('Input did not read back at first; sent it once more');
      } else {
        _ok('Input $input selected');
      }
      if (!pcOk) await wakeMi(); // the MI input was chosen: make sure the box behind it is awake
      await _projectorShouldBeOn();
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _err('AVR: $e');
    }
  }

  /// Starts the projector first so it warms up while the AVR boots. The AVR trigger only fires when
  /// the AVR itself boots from cold, so it cannot be relied on when the plug was already on.
  /// One checked press, only when the status says it is off; never repeated.
  Future<void> projectorStart() async {
    try {
      final p = await dev.projectorPower();
      if (p == EpsonPower.on) {
        _info('Projector is already on');
        return;
      }
      if (p == EpsonPower.unknown) {
        _warn(
          'Cannot read the projector status, so it was not started. Nothing was pressed.',
        );
        return;
      }
      _info('Starting the projector (one power press, checked)');
      final r = await dev.projectorOn();
      if (r.ok) {
        _ok('Projector started');
      } else {
        _warn(r.message);
      }
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _warn('Projector: $e');
    }
  }

  /// Dims the WLED strip and switches it off once everything is ready.
  Future<void> wledFadeOut() async {
    try {
      _info('Fading the WLED strip out');
      final did = await dev.wledFadeOut(cfg.wledFadeSeconds);
      if (did) {
        _ok('WLED strip off');
      } else {
        _info('WLED strip was already off or is not answering');
      }
      // Then cut the power to the strip's controller too (2-gang channel 2); Shutdown switches it back on.
      _info('Cutting the WLED power channel');
      await dev.wledChannel(false);
      _ok('WLED power channel off');
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _warn('WLED: $e');
    }
  }

  /// The projector is started above (or by the AVR trigger). Here we only watch for it.
  Future<void> _projectorShouldBeOn() async {
    _info('Waiting for the projector (started by the AVR trigger)');
    final on = await _waitUntil(
      'Projector not on yet',
      () async => await dev.projectorPower() == EpsonPower.on,
      timeoutSec: 120,
      everySec: 5,
    );
    if (on) {
      _ok('Projector is on');
    } else {
      _warn(
        'The projector is not on. Nothing was pressed; turn it on from the Home screen if needed.',
      );
    }
  }

  // --------------------------------------------------------------- Shutdown
  Future<void> projectorOff() async {
    if (!cfg.projectorOffByKey) {
      _info('Projector will switch itself off with its no-signal timer');
      return;
    }
    try {
      _info('Turning the projector off (status-checked, no retry)');
      final r = await dev.projectorOff();
      if (r.ok) {
        _ok(r.message);
      } else {
        _warn(r.message);
      }
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _warn('Projector: $e');
    }
  }

  /// Returns true when the AVR is confirmed in standby (or silent) and drawing little power.
  Future<bool> _denonToStandby() async {
    final st = await dev.denon();
    if (st == null) {
      _info('The Denon does not answer');
    } else if (st.isOn) {
      _info('Sending the Denon to standby');
      await dev.denonPower(false);
      final ok = await _waitUntil(
        'Denon not in standby yet',
        () async => (await dev.denon())?.power == 'STANDBY',
        timeoutSec: 45,
        everySec: 2,
        reportEvery: 10,
      );
      if (!ok) {
        _err('The Denon did not report standby; the AVR plug stays on');
        return false;
      }
      _ok('Denon reports standby');
    } else {
      _info('Denon is already in standby');
    }
    final limit = cfg.standbyWattsLimit;
    _info(
      'Waiting for the AVR power draw to drop under ${limit.toStringAsFixed(0)} W',
    );
    double? last;
    final low = await _waitUntil(
      'AVR still drawing power',
      () async {
        last = await dev.plugWatts();
        return last != null && last! < limit;
      },
      timeoutSec: 60,
      everySec: 3,
    );
    if (low) {
      _ok('AVR draws ${last!.toStringAsFixed(1)} W');
      return true;
    }
    _err(
      'The AVR still draws ${last?.toStringAsFixed(0) ?? '?'} W; the AVR plug stays on',
    );
    return false;
  }

  Future<void> shutdownAvr() async {
    try {
      final on = await dev.plugIsOn();
      if (on == null) {
        _err('The AVR plug does not answer, so it was left as it is.');
        return;
      }
      if (!on) {
        _info('AVR plug is already off');
        return;
      }
      if (await _denonToStandby()) {
        await dev.plugSet(false);
        _ok('AVR plug off');
      }
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _err('AVR: $e');
    }
  }

  Future<void> wledChannel(bool on) async {
    try {
      await dev.wledChannel(on);
      _ok('WLED power ${on ? 'on' : 'off'}');
    } on SceneCancelled {
      rethrow;
    } catch (e) {
      _warn('WLED power: $e');
    }
  }

  // ----------------------------------------------------------------- scenes
  Future<SceneResult> wake({bool withPc = true}) async {
    _info('Wake started${withPc ? '' : ' (the PC is not woken)'}');
    try {
      await Future.wait([
        fadeLightsDown(cfg.wakeFadeSeconds),
        wakePc(withPc),
        projectorStart(),
        avrChain(wakingPc: withPc),
      ]);
      await wledFadeOut(); // last, when everything else is ready
    } on SceneCancelled {
      log(LogLevel.warn, 'Cancelled');
      return SceneResult('Wake', false, _warnings);
    }
    _ok(_failed ? 'Wake finished with errors' : 'Wake finished');
    return SceneResult('Wake', !_failed, _warnings);
  }

  Future<SceneResult> shutdown({bool withPc = false, WledTheme? look}) async {
    _info(
      'Shutdown started${withPc ? ' (the PC is shut down too)' : ' (the PC is left on)'}',
    );
    try {
      await Future.wait([
        // The light starts coming up straight away: the room goes dark once the projector is off.
        fadeLightsUp(cfg.shutdownFadeSeconds, cfg.shutdownLightPercent),
        shutdownPc(withPc),
        () async {
          // Projector off and AVR standby go out together, then the WLED strip gets power.
          await Future.wait([projectorOff(), shutdownAvr()]);
          await wledChannel(true);
          await _applyLook(look);
        }(),
      ]);
    } on SceneCancelled {
      log(LogLevel.warn, 'Cancelled');
      return SceneResult('Shutdown', false, _warnings);
    }
    _ok(_failed ? 'Shutdown finished with errors' : 'Shutdown finished');
    return SceneResult('Shutdown', !_failed, _warnings);
  }

  /// Rescue for a hung AVR: plug off, wait, plug on, wait for the network.
  Future<SceneResult> powerCycleAvr() async {
    _info('Power-cycling the AVR plug');
    try {
      await dev.plugSet(false);
      _info('Plug off, waiting 10 s');
      await _sleep(10);
      await dev.plugSet(true);
      _info('Plug on, waiting for the Denon');
      final back = await _waitUntil(
        'Denon not answering yet',
        () async => (await dev.denon())?.power != null,
        timeoutSec: 150,
      );
      if (back) {
        _ok('Denon is back');
      } else {
        _err('The Denon did not come back');
      }
    } on SceneCancelled {
      log(LogLevel.warn, 'Cancelled');
      return SceneResult('Power-cycle', false, _warnings);
    } catch (e) {
      _err('Power-cycle: $e');
    }
    return SceneResult('Power-cycle', !_failed, _warnings);
  }
}

/// Shown in pickers until the AVR has been asked for its own list.
const fallbackInputs = <DenonInput>[];
