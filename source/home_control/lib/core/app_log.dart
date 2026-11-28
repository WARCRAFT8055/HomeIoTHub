import 'package:flutter/foundation.dart';

/// Everything the app does with a device, with timings, for the Settings log.
/// Kept in memory (last 600 lines); the user can copy it out and send it.
class AppLog extends ChangeNotifier {
  AppLog._();
  static final AppLog I = AppLog._();

  final List<String> _lines = [];
  List<String> get lines => List.unmodifiable(_lines);

  static String _t(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}:${d.second.toString().padLeft(2, '0')}';

  void add(String tag, String text) {
    final line = '${_t(DateTime.now())} ${tag.padRight(9)} $text';
    _lines.add(line);
    debugPrint(
      'HC $line',
    ); // also in the phone's system log, so it can be read over USB
    if (_lines.length > 600) _lines.removeRange(0, _lines.length - 600);
    notifyListeners();
  }

  void clear() {
    _lines.clear();
    notifyListeners();
  }

  String get text => _lines.join('\n');

  /// Runs [f], logging how long it took, or the error. Rethrows the error.
  Future<T> timed<T>(String tag, String what, Future<T> Function() f) async {
    final sw = Stopwatch()..start();
    try {
      final r = await f();
      add(tag, '$what ok (${sw.elapsedMilliseconds} ms)');
      return r;
    } catch (e) {
      add(
        tag,
        '$what FAILED after ${sw.elapsedMilliseconds} ms: ${e.toString().split('\n').first}',
      );
      rethrow;
    }
  }
}
