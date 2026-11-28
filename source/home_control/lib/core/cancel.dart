import 'dart:async';

/// Lets Stop end a scene at once, even while a call to a device is still waiting for an answer.
class CancelToken {
  final Completer<void> _c = Completer<void>();
  bool get cancelled => _c.isCompleted;

  /// Completes when Stop is pressed.
  Future<void> get onCancel => _c.future;

  void cancel() {
    if (!_c.isCompleted) _c.complete();
  }

  void check() {
    if (cancelled) throw SceneCancelled();
  }

  /// Waits for [f], but gives up immediately (throwing [SceneCancelled]) if Stop is pressed first.
  Future<T> race<T>(Future<T> f) {
    if (cancelled) {
      f.ignore();
      return Future<T>.error(SceneCancelled());
    }
    return Future.any<T>([f, onCancel.then<T>((_) => throw SceneCancelled())]);
  }
}

class SceneCancelled implements Exception {}
