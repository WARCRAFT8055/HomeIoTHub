import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'config/devices.dart';
import 'core/app_log.dart';
import 'core/background.dart';
import 'core/controller.dart';
import 'ui/home_screen.dart';
import 'ui/lights_screen.dart';
import 'ui/settings_screen.dart';
import 'ui/sound_screen.dart';
import 'ui/tv_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();
  Background.init();
  final controller = HomeController(HomeConfig());
  await controller.start();
  AppLog.I.add('app', 'started');
  runApp(HomeControlApp(controller: controller));
  // After the first screen is up, so a system prompt (notifications, battery) never blocks the UI.
  if (controller.keepRunning)
    unawaited(Background.start('Connected to your devices'));
}

class HomeControlApp extends StatelessWidget {
  const HomeControlApp({super.key, required this.controller});

  final HomeController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Home Control',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1E88A8),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: const Color(0xFF1E88A8),
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: Shell(controller: controller),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key, required this.controller});
  final HomeController controller;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _tab = 0;
  String _lastText = '';

  HomeController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c.addListener(_notification);
  }

  @override
  void dispose() {
    c.removeListener(_notification);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Keeps the notification text honest: what the scene is doing, or that devices are connected.
  void _notification() {
    if (!c.keepRunning) return;
    final text = c.sceneRunning
        ? '${c.sceneName} running${c.currentStep == null ? '' : ': ${c.currentStep}'}'
        : 'Connected to your devices';
    if (text != _lastText) {
      _lastText = text;
      Background.setText(text);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) c.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      HomeScreen(c: c),
      SoundScreen(c: c),
      TvScreen(c: c),
      LightsScreen(c: c),
      SettingsScreen(
        c: c,
        onKeepRunningChanged: (on) => on
            ? Background.start('Connected to your devices')
            : Background.stop(),
      ),
    ];
    return Scaffold(
      body: SafeArea(
        child: IndexedStack(index: _tab, children: pages),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.volume_up_outlined),
            selectedIcon: Icon(Icons.volume_up),
            label: 'Sound',
          ),
          NavigationDestination(
            icon: Icon(Icons.tv_outlined),
            selectedIcon: Icon(Icons.tv),
            label: 'TV',
          ),
          NavigationDestination(
            icon: Icon(Icons.lightbulb_outline),
            selectedIcon: Icon(Icons.lightbulb),
            label: 'Lights',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
