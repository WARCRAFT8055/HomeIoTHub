import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_control/config/devices.dart';
import 'package:home_control/core/controller.dart';
import 'package:home_control/core/scene_devices.dart';
import 'package:home_control/drivers/denon.dart';
import 'package:home_control/drivers/wol.dart';
import 'package:home_control/ui/home_screen.dart';
import 'package:home_control/ui/sound_screen.dart';
import 'package:home_control/ui/tv_screen.dart';

const _fonts =
    'C:/Users/anirureddy/devtools/flutter/bin/cache/artifacts/material_fonts';

Future<void> _load(String family, String file) async {
  final loader = FontLoader(family)
    ..addFont(
      Future.value(
        ByteData.sublistView(File('$_fonts/$file').readAsBytesSync()),
      ),
    );
  await loader.load();
}

HomeController _home({bool denonOn = true}) {
  final c = HomeController(HomeConfig());
  c.avrPlugOn = true;
  c.avrWatts = denonOn ? 48 : 6;
  c.denon = DenonState(
    power: denonOn ? 'ON' : 'STANDBY',
    volume: 35,
    volumeMax: 80,
    input: 'SAT/CBL',
    mute: false,
    soundMode: 'MSMUSIC',
    eco: 'AUTO',
    zone2On: false,
  );
  c.inputs = [
    const DenonInput('BD', 'Jio'),
    const DenonInput('SAT/CBL', 'PC'),
    const DenonInput('MPLAY', 'MI'),
    const DenonInput('NET', 'HEOS Music'),
  ];
  c.inputsFromAvr = true;
  c.bulb = BulbReading(on: true, brightness: 700, colourMode: false);
  c.tvPaired = true;
  c.tvHost = '192.168.1.12';
  return c;
}

Widget _app(Widget screen) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: ThemeData(
    colorSchemeSeed: const Color(0xFF1E88A8),
    brightness: Brightness.dark,
    useMaterial3: true,
    fontFamily: 'Roboto',
  ),
  home: Scaffold(body: SafeArea(child: screen)),
);

void main() {
  setUpAll(() async {
    await _load('Roboto', 'roboto-regular.ttf');
    await _load('Roboto', 'roboto-medium.ttf');
    await _load('MaterialIcons', 'materialicons-regular.otf');
  });

  Future<void> shot(WidgetTester t, Widget w, String name) async {
    t.view.physicalSize = const Size(720, 1520);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(w));
    await t.pump(const Duration(milliseconds: 300));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets(
    'sound, Denon on',
    (t) async => shot(t, SoundScreen(c: _home()), 'sound_on'),
  );
  testWidgets(
    'tv remote',
    (t) async => shot(t, TvScreen(c: _home()), 'tv_remote'),
  );

  testWidgets('the stereo switch stays usable while a scene runs', (t) async {
    final c = _home();
    c.stereoOn = true;
    c.wledPowerOn = true;
    c.sceneRunning = true;
    t.view.physicalSize = const Size(720, 1520);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(HomeScreen(c: c)));
    await t.pump();
    await t.scrollUntilVisible(find.text('WLED strip power'), 300, scrollable: find.byType(Scrollable).first);
    Switch switchIn(String title) => t.widget<Switch>(
      find.descendant(
        of: find
            .ancestor(of: find.text(title), matching: find.byType(Card))
            .first,
        matching: find.byType(Switch),
      ),
    );
    expect(
      switchIn('Stereo').onChanged,
      isNotNull,
      reason: 'Stereo is independent of the scenes',
    );
    expect(
      switchIn('WLED strip power').onChanged,
      isNull,
      reason: 'the strip power is owned by the scene while it runs',
    );
  });

  testWidgets('shutdown dialog (no Mi box option any more)', (t) async {
    final c = _home();
    c.pcSeen = SeenVia.ping;
    c.lookMode = 'same'; // the look is otherwise random, and the picture must not change between runs
    t.view.physicalSize = const Size(720, 1520);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(HomeScreen(c: c)));
    await t.tap(find.text('Shutdown').first, warnIfMissed: false);
    await t.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 3),
    );
    expect(
      find.text('Shutdown now?'),
      findsOneWidget,
      reason: 'the dialog opened',
    );
    expect(
      find.text('Put the Mi box to sleep too?'),
      findsNothing,
      reason: 'Shutdown leaves the Mi box alone',
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/shutdown_dialog.png'),
    );
  });
}
