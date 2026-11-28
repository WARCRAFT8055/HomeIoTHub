import 'package:flutter/painting.dart' show Color;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';

/// Keeps the app alive with the screen off: an Android foreground service (a notification the
/// system requires), plus a Wi-Fi lock and a wake lock so scenes finish and devices stay reachable.
class Background {
  static bool _inited = false;

  /// The film-clapper icon in the status bar (drawable ic_stat_movie, named in AndroidManifest.xml).
  static const _icon = NotificationIcon(
    metaDataName: 'com.homecontrol.notification_icon',
    backgroundColor: Color(0xFF1B1F3B),
  );

  static void init() {
    if (_inited) return;
    _inited = true;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'home_control',
        channelName: 'Home Control',
        channelDescription: 'Keeps Home Control connected to your devices',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: false,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  static Future<void> start(String text) async {
    try {
      init();
      final perm = await FlutterForegroundTask.checkNotificationPermission();
      if (perm != NotificationPermission.granted)
        await FlutterForegroundTask.requestNotificationPermission();
      // Ask about the battery exemption once only; the user can still change it in Android settings.
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool('batteryAsked') ?? false) &&
          !await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
        await prefs.setBool('batteryAsked', true);
        await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      }
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.updateService(
          notificationTitle: 'Home Control',
          notificationText: text,
          notificationIcon: _icon,
        );
        return;
      }
      final r = await FlutterForegroundTask.startService(
        serviceId: 256,
        notificationTitle: 'Home Control',
        notificationText: text,
        notificationIcon: _icon,
      );
      AppLog.I.add(
        'background',
        'service start: ${r is ServiceRequestSuccess ? 'ok' : r}',
      );
    } catch (e) {
      AppLog.I.add('background', 'service start FAILED: $e');
    }
  }

  static Future<void> setText(String text) async {
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.updateService(
          notificationTitle: 'Home Control',
          notificationText: text,
          notificationIcon: _icon,
        );
      }
    } catch (_) {}
  }

  static Future<void> stop() async {
    try {
      await FlutterForegroundTask.stopService();
      AppLog.I.add('background', 'service stopped');
    } catch (e) {
      AppLog.I.add('background', 'service stop FAILED: $e');
    }
  }
}
