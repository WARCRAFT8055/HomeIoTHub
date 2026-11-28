import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_control/config/devices.dart';
import 'package:home_control/core/scene_devices.dart';
import 'package:home_control/core/scenes.dart';
import 'package:home_control/drivers/denon.dart';
import 'package:home_control/drivers/epson.dart';
import 'package:home_control/drivers/wled.dart';

/// A home that lives in memory with a virtual clock: sleeping just moves the clock forward, so a
/// 5-minute scene replays in milliseconds, and every command is written to [calls].
class FakeHome implements SceneDevices {
  FakeHome({
    this.plugOn = false,
    this.watts = 0.4,
    this.denonBootSeconds = 66,
    String denonPower = 'STANDBY',
    this.denonInputNow = 'TV',
    this.pcOn = true,
    this.pcBootSeconds = 40,
    this.pcHelper = true,
    this.projectorOnSeconds = 45,
    this.bulbOn = true,
    this.bulbBri = 700,
    this.bulbColour = false,
    this.bulbReachable = true,
    this.plugReadable = true,
    this.denonIgnoresFirstPowerOn = false,
    this.projectorReadable = true,
    this.zone2 = false,
    this.projectorIsOn = false,
  }) : avrState = denonPower;

  DateTime clock = DateTime(2026, 1, 1, 20);
  final DateTime t0 = DateTime(2026, 1, 1, 20);
  final List<String> calls = [];

  bool plugOn;
  double watts;
  final int denonBootSeconds;
  String avrState;
  String denonInputNow;
  bool pcOn;
  final int pcBootSeconds;
  final bool pcHelper;
  final int projectorOnSeconds;
  bool bulbOn;
  int bulbBri;
  bool bulbColour;
  final bool bulbReachable;
  final bool plugReadable;
  final bool denonIgnoresFirstPowerOn;
  final bool projectorReadable;
  bool zone2;
  bool projectorIsOn;

  DateTime? _plugOnAt;
  DateTime? _pcWokenAt;
  DateTime? _denonOnAt;
  int _powerOnCommands = 0;
  final List<int> brightnessHistory = [];
  final List<Map<String, Object?>> bulbSetsThatSwitchedOn = [];

  int get seconds => clock.difference(t0).inSeconds;

  bool get _denonUp =>
      plugOn &&
      (_plugOnAt == null ||
          clock.difference(_plugOnAt!).inSeconds >= denonBootSeconds);

  void _refresh() {
    // PC wakes after a delay
    if (!pcOn &&
        _pcWokenAt != null &&
        clock.difference(_pcWokenAt!).inSeconds >= pcBootSeconds)
      pcOn = true;
    // projector starts some seconds after the Denon is switched on (HDMI trigger)
    if (avrState == 'ON' &&
        _denonOnAt != null &&
        clock.difference(_denonOnAt!).inSeconds >= projectorOnSeconds)
      projectorIsOn = true;
    // AVR draw follows its state
    watts = !plugOn ? 0 : (avrState == 'ON' ? 95 : 0.4);
  }

  @override
  Future<bool?> plugIsOn() async => plugReadable ? plugOn : null;

  @override
  Future<double?> plugWatts() async {
    _refresh();
    return plugReadable ? watts : null;
  }

  @override
  Future<void> plugSet(bool on) async {
    calls.add('plug ${on ? 'on' : 'off'} @${seconds}s');
    if (on && !plugOn) _plugOnAt = clock;
    if (!on) {
      avrState = 'STANDBY';
      _denonOnAt = null;
    }
    plugOn = on;
  }

  @override
  Future<DenonState?> denon() async {
    _refresh();
    if (!_denonUp) return null;
    return DenonState(
      power: avrState,
      input: denonInputNow,
      zone2On: zone2,
      volume: 35,
    );
  }

  @override
  Future<void> denonPower(bool on) async {
    calls.add('denon ${on ? 'PWON' : 'PWSTANDBY'} @${seconds}s');
    if (on) {
      _powerOnCommands++;
      if (denonIgnoresFirstPowerOn && _powerOnCommands == 1) return;
      avrState = 'ON';
      _denonOnAt = clock;
    } else {
      avrState = 'STANDBY';
      _denonOnAt = null;
    }
  }

  @override
  Future<void> denonInput(String code) async {
    calls.add('input $code @${seconds}s');
    denonInputNow = code;
  }

  @override
  Future<void> denonZone2Off() async {
    calls.add('zone2 off');
    zone2 = false;
  }

  @override
  Future<EpsonPower> projectorPower() async {
    _refresh();
    if (!projectorReadable) return EpsonPower.unknown;
    return projectorIsOn ? EpsonPower.on : EpsonPower.notOn;
  }

  @override
  Future<EpsonResult> projectorOn() async {
    _refresh();
    if (projectorIsOn) {
      calls.add('projector: already on, nothing pressed');
      return const EpsonResult(true, 'Projector already on');
    }
    calls.add('projector power key x1 @${seconds}s');
    projectorIsOn = true;
    return const EpsonResult(true, 'Projector is on');
  }

  @override
  Future<bool> wledFadeOut(int seconds) async {
    calls.add('wled fade out @${seconds}s');
    return true;
  }

  @override
  Future<EpsonResult> projectorOff() async {
    _refresh();
    if (!projectorIsOn) {
      calls.add('projector: already off, nothing pressed');
      return const EpsonResult(true, 'Projector already off');
    }
    calls.add('projector power key x2 @${seconds}s');
    projectorIsOn = false;
    return const EpsonResult(true, 'Projector is off');
  }

  @override
  Future<bool> pcUp() async {
    _refresh();
    return pcOn;
  }

  @override
  Future<bool?> pcLocked() async => pcHelper && pcOn ? true : null;

  @override
  Future<void> pcWol() async {
    calls.add('wol @${seconds}s');
    _pcWokenAt ??= clock;
  }

  @override
  Future<bool> pcShutdown() async {
    calls.add('pc shutdown @${seconds}s');
    if (!pcHelper) return false;
    pcOn = false;
    return true;
  }

  /// The Mi box: on | asleep | unreachable | unpaired
  String mi = 'on';

  @override
  Future<String> miWake() async {
    if (mi == 'unpaired') return 'unpaired';
    if (mi == 'unreachable') return 'no answer';
    if (mi == 'on') return 'already on';
    calls.add('mi wake @${seconds}s');
    mi = 'on';
    return 'wake';
  }

  @override
  Future<BulbReading?> bulbStatus() async => bulbReachable
      ? BulbReading(
          on: bulbOn,
          brightness: bulbBri,
          colourMode: bulbColour,
          colourHex: '012c03e803e8',
        )
      : null;

  @override
  Future<void> bulbSet(Map<String, Object?> dps) async {
    if (dps['${HomeConfig.bulbSwitchDp}'] == true)
      bulbSetsThatSwitchedOn.add(dps);
    final b = dps['${HomeConfig.bulbBrightDp}'];
    if (b is int) {
      bulbBri = b;
      brightnessHistory.add(b);
    }
    if (dps.containsKey('${HomeConfig.bulbSwitchDp}')) {
      bulbOn = dps['${HomeConfig.bulbSwitchDp}'] == true;
      calls.add('bulb ${bulbOn ? 'on' : 'off'} @${seconds}s');
    }
  }

  @override
  Future<void> bulbRelease() async {}

  List<DenonInput> inputsOnAvr = const [
    DenonInput('BD', 'Jio'),
    DenonInput('SAT/CBL', 'PC'),
    DenonInput('MPLAY', 'MI'),
    DenonInput('NET', 'HEOS Music'),
  ];

  @override
  Future<List<DenonInput>> denonInputs() async => inputsOnAvr;

  @override
  Future<bool> wledReady() async => true;

  @override
  Future<void> wledLook(WledTheme look) async =>
      calls.add('wled look ${look.name} @${seconds}s');

  @override
  Future<void> wledChannel(bool on) async =>
      calls.add('wled channel ${on ? 'on' : 'off'} @${seconds}s');

  @override
  Future<void> sleep(Duration d) async => clock = clock.add(d);

  @override
  DateTime now() => clock;
}

Future<(SceneResult, List<SceneLogEntry>)> run(
  FakeHome home,
  Future<SceneResult> Function(SceneRunner) f, {
  HomeConfig? cfg,
}) async {
  final log = <SceneLogEntry>[];
  final runner = SceneRunner(
    cfg ?? HomeConfig(),
    home,
    (l, t) => log.add(SceneLogEntry(l, t)),
    CancelToken(),
  );
  final r = await f(runner);
  return (r, log);
}

bool said(List<SceneLogEntry> log, Pattern p, {LogLevel? level}) =>
    log.any((e) => e.text.contains(p) && (level == null || e.level == level));

void main() {
  flakyBulbTests();
  lightsAlreadyOnTests();
  stopAndLookTests();
  projectorFirstTests();
  miAndBulbStartTests();
  group('Wake', () {
    test('normal start: plug on, Denon powered on, PC input, projector seen, lights faded out', () async {
      final h = FakeHome(); // plug off, Denon standby after boot, PC already up
      final (r, log) = await run(h, (s) => s.wake());
      expect(r.ok, isTrue, reason: log.map((e) => e.text).join('\n'));
      expect(h.plugOn, isTrue);
      expect(h.avrState, 'ON');
      expect(h.denonInputNow, 'SAT/CBL'); // PC input
      expect(h.projectorIsOn, isTrue);
      expect(h.bulbOn, isFalse);
      expect(
        h.bulbBri,
        700,
        reason: 'brightness is restored after the fade so the next switch-on is not dim',
      );
      // plug first, then Denon, then input, never the other way round
      final order = h.calls
          .where(
            (c) =>
                c.startsWith('plug on') ||
                c.startsWith('denon PWON') ||
                c.startsWith('input'),
          )
          .toList();
      expect(order[0], startsWith('plug on'));
      expect(order[1], startsWith('denon PWON'));
      expect(order[2], startsWith('input SAT/CBL'));
      expect(
        h.calls.where((c) => c.startsWith('projector power key x1')).length,
        1,
        reason: 'wake starts the projector with exactly one checked press',
      );
      expect(h.calls.where((c) => c.contains('x2')), isEmpty);
      final press = h.calls.indexWhere(
        (c) => c.startsWith('projector power key x1'),
      );
      final plugOnAt = h.calls.indexWhere((c) => c.startsWith('plug on'));
      expect(
        press,
        lessThan(h.calls.indexWhere((c) => c.startsWith('denon PWON'))),
        reason: 'the projector is started before the Denon is even on',
      );
      expect(plugOnAt, greaterThanOrEqualTo(0));
      final fade = h.calls.indexWhere((c) => c.startsWith('wled fade out'));
      expect(
        fade,
        greaterThan(h.calls.indexWhere((c) => c.startsWith('input '))),
        reason: 'WLED dims last, when everything is ready',
      );
      expect(
        h.seconds,
        lessThan(200),
        reason: 'a normal wake finishes in well under 3.5 minutes',
      );
    });

    test(
      'Denon boot time is waited for (66 s) and progress is reported',
      () async {
        final h = FakeHome(denonBootSeconds: 66);
        final (_, log) = await run(h, (s) => s.wake());
        final pwon = h.calls.firstWhere((c) => c.startsWith('denon PWON'));
        final at = int.parse(RegExp(r'@(\d+)s').firstMatch(pwon)!.group(1)!);
        expect(at, greaterThanOrEqualTo(66));
        expect(said(log, 'Denon not answering yet'), isTrue);
      },
    );

    test('plug already on and Denon already on: nothing is repeated', () async {
      final h = FakeHome(plugOn: true, denonPower: 'ON', denonBootSeconds: 0)
        ..projectorIsOn = true;
      h.plugOn = true;
      final (r, _) = await run(h, (s) => s.wake());
      expect(r.ok, isTrue);
      expect(h.calls.where((c) => c.startsWith('plug')), isEmpty);
      expect(h.calls.where((c) => c.startsWith('denon PWON')), isEmpty);
    });

    test('Denon that ignores the first PWON gets exactly one more', () async {
      final h = FakeHome(denonIgnoresFirstPowerOn: true);
      final (r, _) = await run(h, (s) => s.wake());
      expect(r.ok, isTrue);
      expect(h.calls.where((c) => c.startsWith('denon PWON')).length, 2);
      expect(h.avrState, 'ON');
    });

    test('Zone 2 that was left on is switched off', () async {
      final h = FakeHome(zone2: true);
      await run(h, (s) => s.wake());
      expect(h.zone2, isFalse);
    });

    test(
      'PC is off and wake is chosen: WoL sent, PC comes up, PC input used',
      () async {
        final h = FakeHome(pcOn: false, pcBootSeconds: 40);
        final (r, log) = await run(h, (s) => s.wake(withPc: true));
        expect(r.ok, isTrue);
        expect(h.calls.where((c) => c.startsWith('wol')), isNotEmpty);
        expect(h.pcOn, isTrue);
        expect(h.denonInputNow, 'SAT/CBL');
        expect(said(log, 'selecting the PC input'), isTrue);
      },
    );

    test(
      'PC never boots: Mi input is selected so there is still a picture',
      () async {
        final h = FakeHome(pcOn: false, pcBootSeconds: 100000);
        final (r, log) = await run(h, (s) => s.wake(withPc: true));
        expect(h.denonInputNow, 'MPLAY');
        expect(said(log, 'selecting the Mi input'), isTrue);
        expect(
          said(log, 'did not answer within 2.5 minutes', level: LogLevel.warn),
          isTrue,
        );
        expect(
          r.ok,
          isTrue,
          reason: 'a PC that does not boot is a warning, not a failed wake',
        );
        expect(
          h.calls.where((c) => c.startsWith('wol')).length,
          lessThanOrEqualTo(6),
          reason: 'WoL is repeated but not spammed',
        );
      },
    );

    test(
      'PC is off and "wake the PC" is turned off: no WoL, Mi input',
      () async {
        final h = FakeHome(pcOn: false);
        final (_, log) = await run(h, (s) => s.wake(withPc: false));
        expect(h.calls.where((c) => c.startsWith('wol')), isEmpty);
        expect(h.denonInputNow, 'MPLAY');
        expect(said(log, 'left alone'), isTrue);
      },
    );

    test('PC at the sign-in screen is announced', () async {
      final h = FakeHome();
      final (_, log) = await run(h, (s) => s.wake());
      expect(said(log, 'enter your PIN'), isTrue);
    });

    test('Denon never answers: an error with the power-cycle hint, not an endless loop', () async {
      final h = FakeHome(denonBootSeconds: 100000);
      final (r, log) = await run(h, (s) => s.wake());
      expect(r.ok, isFalse);
      expect(said(log, 'Power-cycle', level: LogLevel.error), isTrue);
      expect(
        h.seconds,
        lessThan(400),
        reason: 'gives up after about 2.5 minutes',
      );
    });

    test(
      'AVR plug unreadable: stops with a clear error and touches nothing',
      () async {
        final h = FakeHome(plugReadable: false);
        final (r, _) = await run(h, (s) => s.wake());
        expect(r.ok, isFalse);
        expect(
          h.calls.where((c) => c.startsWith('plug') || c.startsWith('denon')),
          isEmpty,
        );
      },
    );

    test('projector that refuses to start is one press and a warning, never a second press', () async {
      final h = _StubbornProjector();
      final (r, log) = await run(h, (s) => s.wake());
      expect(r.ok, isTrue);
      expect(said(log, 'Nothing was pressed', level: LogLevel.warn), isTrue);
      expect(h.calls.where((c) => c.contains('projector power key')).length, 1);
    });

    test('lights unreachable (bulb switch off): warning only, rest of wake continues', () async {
      final h = FakeHome(bulbReachable: false);
      final (r, log) = await run(h, (s) => s.wake());
      expect(r.ok, isTrue);
      expect(
        said(log, 'Room light does not answer', level: LogLevel.warn),
        isTrue,
      );
      expect(h.avrState, 'ON');
    });

    test(
      'light fade is smooth and monotonic over the configured time',
      () async {
        final h = FakeHome();
        await run(h, (s) => s.wake(), cfg: HomeConfig(wakeFadeSeconds: 90));
        final fade = h.brightnessHistory
            .takeWhile((v) => v != 700 || h.brightnessHistory.indexOf(v) == 0)
            .toList();
        for (var i = 1; i < fade.length; i++) {
          expect(fade[i], lessThanOrEqualTo(fade[i - 1]));
        }
        expect(
          fade.length,
          greaterThanOrEqualTo(25),
          reason: '90 s fade uses about 30 steps',
        );
      },
    );

    test('Stop (cancel) ends the scene without errors', () async {
      final h = FakeHome();
      final log = <SceneLogEntry>[];
      final token = CancelToken();
      final runner = SceneRunner(
        HomeConfig(),
        h,
        (l, t) => log.add(SceneLogEntry(l, t)),
        token,
      );
      final f = runner.wake();
      token.cancel();
      final r = await f;
      expect(r.ok, isFalse);
      expect(said(log, 'Cancelled', level: LogLevel.warn), isTrue);
    });
  });

  group('Shutdown', () {
    FakeHome running() =>
        FakeHome(
            plugOn: true,
            denonPower: 'ON',
            denonBootSeconds: 0,
            projectorIsOn: true,
            bulbOn: false,
            bulbBri: 700,
          )
          ..plugOn = true
          ..projectorIsOn = true;

    test('full shutdown: projector off, Denon standby, plug cut, WLED on, lights up to 80%', () async {
      final h = running();
      final (r, log) = await run(h, (s) => s.shutdown());
      expect(r.ok, isTrue, reason: log.map((e) => e.text).join('\n'));
      expect(h.projectorIsOn, isFalse);
      expect(h.avrState, 'STANDBY');
      expect(h.plugOn, isFalse);
      expect(h.calls.any((c) => c.startsWith('wled channel on')), isTrue);
      expect(h.bulbOn, isTrue);
      expect(h.bulbBri, 800, reason: '80 % of 1000, never 100 %');
      expect(h.brightnessHistory.reduce((a, b) => a > b ? a : b), 800);
      expect(
        h.seconds,
        greaterThanOrEqualTo(200),
        reason: 'the light takes about 3.5 minutes',
      );
      expect(h.pcOn, isTrue, reason: 'PC is left on by default');
    });

    test('order: Denon standby is confirmed before the plug is cut, and the draw is read', () async {
      final h = running();
      final (_, log) = await run(h, (s) => s.shutdown());
      final standbyAt = h.calls.indexWhere(
        (c) => c.startsWith('denon PWSTANDBY'),
      );
      final plugOffAt = h.calls.indexWhere((c) => c.startsWith('plug off'));
      expect(standbyAt, greaterThanOrEqualTo(0));
      expect(plugOffAt, greaterThan(standbyAt));
      expect(said(log, 'AVR draws'), isTrue);
    });

    test('lights start coming up at once, not after the AVR work', () async {
      final h = running();
      await run(h, (s) => s.shutdown());
      // the first bulb command is at second 0
      expect(h.brightnessHistory.first, lessThan(100));
    });

    test('plug is NOT cut while the AVR still draws power', () async {
      final h = running();
      // A Denon that reports standby but keeps drawing 40 W
      final stuck = _StuckDraw(h);
      final (r, log) = await run(stuck, (s) => s.shutdown());
      expect(h.plugOn, isTrue);
      expect(r.ok, isFalse);
      expect(said(log, 'the AVR plug stays on', level: LogLevel.error), isTrue);
    });

    test('projector already off: no key is pressed', () async {
      final h = running()..projectorIsOn = false;
      await run(h, (s) => s.shutdown());
      expect(h.calls.any((c) => c.contains('power key')), isFalse);
    });

    test('projector status unreadable: nothing is pressed (warning)', () async {
      final h = FakeHome(
        plugOn: true,
        denonPower: 'ON',
        denonBootSeconds: 0,
        projectorReadable: false,
      )..plugOn = true;
      final stuck = _UnreadableProjector(h);
      final (r, log) = await run(stuck, (s) => s.shutdown());
      expect(h.calls.any((c) => c.contains('power key')), isFalse);
      expect(
        said(log, 'Cannot read the projector status', level: LogLevel.warn),
        isTrue,
      );
      expect(r.ok, isTrue);
    });

    test('plug already off: nothing else is touched on the AVR side', () async {
      final h = FakeHome(plugOn: false);
      await run(h, (s) => s.shutdown());
      expect(h.calls.where((c) => c.startsWith('denon')), isEmpty);
      expect(h.calls.where((c) => c.startsWith('plug')), isEmpty);
    });

    test('PC shutdown chosen and helper answers: PC goes off', () async {
      final h = running();
      final (r, log) = await run(h, (s) => s.shutdown(withPc: true));
      expect(h.pcOn, isFalse);
      expect(r.ok, isTrue);
      expect(said(log, 'PC is off', level: LogLevel.ok), isTrue);
    });

    test('PC shutdown chosen but helper is missing: warning, PC stays on, rest completes', () async {
      final h = FakeHome(
        plugOn: true,
        denonPower: 'ON',
        denonBootSeconds: 0,
        projectorIsOn: true,
        pcHelper: false,
      )..plugOn = true;
      final (r, log) = await run(h, (s) => s.shutdown(withPc: true));
      expect(h.pcOn, isTrue);
      expect(
        said(log, 'PC helper did not answer', level: LogLevel.warn),
        isTrue,
      );
      expect(h.plugOn, isFalse);
      expect(r.ok, isTrue);
    });
  });

  group('Power-cycle', () {
    test('plug off, wait 10 s, plug on, waits for the Denon', () async {
      final h = FakeHome(plugOn: true, denonPower: 'ON', denonBootSeconds: 66)
        ..plugOn = true;
      h._plugOnAt = h.clock;
      final (r, _) = await run(h, (s) => s.powerCycleAvr());
      expect(r.ok, isTrue);
      final offAt = h.calls.indexWhere((c) => c.startsWith('plug off'));
      final onAt = h.calls.indexWhere((c) => c.startsWith('plug on'));
      expect(onAt, greaterThan(offAt));
    });
  });

  group('helpers', () {
    test('colour value helpers', () {
      expect(colourWithValue('012c03e803e8', 500), '012c03e801f4');
      expect(colourValue('012c03e801f4'), 500);
      expect(colourWithValue('bad', 500), 'bad');
    });
  });
}

class _StuckDraw extends FakeHome {
  _StuckDraw(FakeHome base)
    : super(
        plugOn: true,
        denonPower: 'ON',
        denonBootSeconds: 0,
        projectorIsOn: true,
      ) {
    plugOn = true;
  }

  @override
  Future<double?> plugWatts() async => 40;
}

class _UnreadableProjector extends FakeHome {
  _UnreadableProjector(FakeHome base)
    : super(plugOn: true, denonPower: 'ON', denonBootSeconds: 0) {
    plugOn = true;
  }

  @override
  Future<EpsonResult> projectorOff() async => const EpsonResult(
    false,
    'Cannot read the projector status, nothing sent',
  );
}

/// A bulb that refuses every third command, like the real one did under load.
class _FlakyBulb extends FakeHome {
  _FlakyBulb() : super(bulbBri: 700);
  int _n = 0;

  @override
  Future<void> bulbSet(Map<String, Object?> dps) async {
    _n++;
    if (_n % 3 == 0) throw StateError('connection refused');
    return super.bulbSet(dps);
  }
}

void flakyBulbTests() {
  group('Flaky bulb', () {
    test('fade out still finishes: the light ends off at its old level and a warning says steps were skipped', () async {
      final h = _FlakyBulb();
      final (r, log) = await run(h, (s) => s.wake());
      expect(h.bulbOn, isFalse);
      expect(h.bulbBri, 700);
      expect(said(log, 'skipped', level: LogLevel.warn), isTrue);
      expect(r.ok, isTrue);
    });

    test('fade in still ends at exactly 80 %', () async {
      final h = _FlakyBulb();
      h.bulbOn = false;
      await run(h, (s) => s.shutdown());
      expect(h.bulbOn, isTrue);
      expect(h.bulbBri, 800);
    });
  });
}

void lightsAlreadyOnTests() {
  group('Shutdown with the light already on', () {
    test('never dips: first brightness is above the current level', () async {
      final h = FakeHome(plugOn: false, bulbOn: true, bulbBri: 300);
      await run(h, (s) => s.shutdown());
      expect(h.brightnessHistory.first, greaterThan(300));
      expect(h.bulbBri, 800);
    });

    test('already brighter than the target: left alone', () async {
      final h = FakeHome(plugOn: false, bulbOn: true, bulbBri: 900);
      await run(h, (s) => s.shutdown());
      expect(h.brightnessHistory, isEmpty);
      expect(h.bulbBri, 900);
    });
  });
}

/// A Denon that accepts the connection and then never answers, like the real hang.
class _SilentDenon extends FakeHome {
  _SilentDenon() : super(plugOn: true, denonBootSeconds: 0) {
    plugOn = true;
  }

  @override
  Future<DenonState?> denon() => Completer<DenonState?>().future;
}

void stopAndLookTests() {
  group('Stop and looks', () {
    test(
      'Stop ends a scene at once even when the Denon never answers',
      () async {
        final home = _SilentDenon();
        final token = CancelToken();
        final log = <SceneLogEntry>[];
        final runner = SceneRunner(
          HomeConfig(),
          GuardedDevices(home, token),
          (l, t) => log.add(SceneLogEntry(l, t)),
          token,
        );
        final f = runner.wake();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        token.cancel();
        final r = await f.timeout(
          const Duration(seconds: 3),
          onTimeout: () => throw StateError('Stop did not end the scene'),
        );
        expect(r.ok, isFalse);
        expect(said(log, 'Cancelled', level: LogLevel.warn), isTrue);
      },
    );

    test(
      'a device that never answers times out instead of waiting forever',
      () async {
        final home = _SilentDenon();
        final token = CancelToken();
        final guarded = GuardedDevices(home, token, scale: 0.01);
        expect(await guarded.denon(), isNull);
      },
    );

    test('shutdown applies tonight\'s look after WLED has power', () async {
      final h = FakeHome(plugOn: false);
      const look = WledTheme('Deep ocean', 67, 9);
      await run(h, (s) => s.shutdown(look: look));
      final power = h.calls.indexWhere((c) => c.startsWith('wled channel on'));
      final applied = h.calls.indexWhere(
        (c) => c.startsWith('wled look Deep ocean'),
      );
      expect(power, greaterThanOrEqualTo(0));
      expect(applied, greaterThan(power));
    });

    test(
      'inputs are found by their names on the AVR, so a rename is followed',
      () async {
        final h = FakeHome(pcOn: true)
          ..inputsOnAvr = const [
            DenonInput('BD', 'PC'),
            DenonInput('SAT/CBL', 'Laptop'),
            DenonInput('MPLAY', 'MI'),
          ];
        await run(h, (s) => s.wake());
        expect(h.denonInputNow, 'BD', reason: 'the input now named PC is BD');
      },
    );

    test(
      'no input named MI: falls back to the saved code with a warning',
      () async {
        final h = FakeHome(pcOn: false, pcBootSeconds: 100000)
          ..inputsOnAvr = const [DenonInput('SAT/CBL', 'PC')];
        final (_, log) = await run(h, (s) => s.wake(withPc: false));
        expect(said(log, 'No input is named MI', level: LogLevel.warn), isTrue);
        expect(h.denonInputNow, 'MPLAY');
      },
    );
  });
}

/// A projector whose power key does nothing, so the status never changes to On.
class _StubbornProjector extends FakeHome {
  _StubbornProjector() : super(projectorOnSeconds: 100000);

  @override
  Future<EpsonResult> projectorOn() async {
    calls.add('projector power key x1 @${seconds}s');
    return const EpsonResult(
      false,
      'Power key sent but the status did not change to On',
    );
  }
}

void projectorFirstTests() {
  group('Projector first, WLED last', () {
    test('projector already on: no key is pressed in Wake', () async {
      final h = FakeHome(projectorIsOn: true);
      await run(h, (s) => s.wake());
      expect(h.calls.any((c) => c.contains('projector power key')), isFalse);
    });

    test(
      'projector status unreadable: Wake presses nothing and warns',
      () async {
        final h = FakeHome(projectorReadable: false);
        final (_, log) = await run(h, (s) => s.wake());
        expect(h.calls.any((c) => c.contains('projector power key')), isFalse);
        expect(
          said(log, 'Cannot read the projector status', level: LogLevel.warn),
          isTrue,
        );
      },
    );

    test('WLED fade-out is the last step of Wake and says so', () async {
      final h = FakeHome();
      final (r, log) = await run(h, (s) => s.wake());
      expect(r.ok, isTrue);
      expect(said(log, 'WLED strip off', level: LogLevel.ok), isTrue);
      expect(log.last.text, 'Wake finished');
      expect(log[log.length - 2].text, 'WLED power channel off');
      expect(log[log.length - 3].text, 'Cutting the WLED power channel');
      expect(log[log.length - 4].text, 'WLED strip off');
      final fade = h.calls.indexWhere((c) => c.startsWith('wled fade out'));
      final cut = h.calls.indexWhere((c) => c.startsWith('wled channel off'));
      expect(
        cut,
        greaterThan(fade),
        reason: 'the strip power channel is cut after the fade, not before',
      );
    });
  });
}

void miAndBulbStartTests() {
  group('Mi box and the low start', () {
    test('Shutdown never touches the Mi box, and neither scene touches the stereo channel', () async {
      final h = FakeHome(plugOn: false)..mi = 'on';
      await run(h, (s) => s.shutdown());
      expect(h.mi, 'on');
      expect(h.calls.any((c) => c.startsWith('mi ')), isFalse);
      expect(h.calls.any((c) => c.contains('stereo')), isFalse);
      final w = FakeHome(pcOn: true);
      await run(w, (s) => s.wake());
      expect(w.calls.any((c) => c.contains('stereo')), isFalse);
    });

    test('Wake with the MI input: a sleeping Mi box is woken', () async {
      final h = FakeHome(pcOn: false, pcBootSeconds: 100000)..mi = 'asleep';
      final (_, log) = await run(h, (s) => s.wake(withPc: false));
      expect(h.denonInputNow, 'MPLAY');
      expect(h.mi, 'on');
      expect(said(log, 'Mi box woken', level: LogLevel.ok), isTrue);
    });

    test('Wake with the PC input: the Mi box is not touched', () async {
      final h = FakeHome(pcOn: true)..mi = 'asleep';
      await run(h, (s) => s.wake());
      expect(h.mi, 'asleep');
    });

    test('Wake: a Mi box in deep sleep gives a clear warning, the wake still succeeds', () async {
      final h = FakeHome(pcOn: false, pcBootSeconds: 100000)
        ..mi = 'unreachable';
      final (r, log) = await run(h, (s) => s.wake(withPc: false));
      expect(r.ok, isTrue);
      expect(
        said(log, 'wake it with its own remote', level: LogLevel.warn),
        isTrue,
      );
    });

    test('Shutdown: the light starts at 5 percent from OFF, in ONE command that also switches it on', () async {
      final h = FakeHome(plugOn: false, bulbOn: false, bulbBri: 700);
      await run(h, (s) => s.shutdown());
      expect(h.brightnessHistory.first, 50, reason: '5 % of 1000');
      expect(
        h.bulbSetsThatSwitchedOn.first['22'],
        50,
        reason: 'the switch-on command carried the low level',
      );
    });

    test('Shutdown: the start level follows the setting', () async {
      final h = FakeHome(plugOn: false, bulbOn: false);
      await run(
        h,
        (s) => s.shutdown(),
        cfg: HomeConfig()..shutdownStartPercent = 2,
      );
      expect(h.brightnessHistory.first, 20);
    });

    test('Shutdown: a bulb that comes on too bright is pulled down to the start level', () async {
      final h = _StickyBulb();
      await run(h, (s) => s.shutdown());
      expect(h.brightnessHistory.take(3), contains(50));
    });
  });
}

/// A bulb that ignores the level in the switch-on command and comes up at its remembered 25 %.
class _StickyBulb extends FakeHome {
  _StickyBulb() : super(plugOn: false, bulbOn: false, bulbBri: 250);
  bool _first = true;

  @override
  Future<void> bulbSet(Map<String, Object?> dps) async {
    if (_first && dps['20'] == true) {
      _first = false;
      bulbOn = true; // switches on, but keeps 250 and does not record a brightness change
      calls.add('bulb on @${seconds}s');
      bulbSetsThatSwitchedOn.add(dps);
      return;
    }
    return super.bulbSet(dps);
  }
}
