/// Raised when a job's cooperative cancellation token is triggered.
class TaskCancelled implements Exception {
  const TaskCancelled([this.message = '已取消']);

  final String message;

  @override
  String toString() => message;
}

typedef CancelListener = void Function();

/// Cooperative cancellation signal with listeners to abort active HTTP clients
/// or child processes immediately when cancelled.
class CancellationToken {
  bool _cancelled = false;
  final Set<CancelListener> _listeners = {};

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final snapshot = List<CancelListener>.of(_listeners);
    for (final listener in snapshot) {
      try {
        listener();
      } catch (_) {}
    }
  }

  void clear() {
    _cancelled = false;
  }

  void throwIfCancelled() {
    if (_cancelled) throw const TaskCancelled();
  }

  void addListener(CancelListener listener) {
    if (_cancelled) {
      try {
        listener();
      } catch (_) {}
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(CancelListener listener) {
    _listeners.remove(listener);
  }
}

void throwIfCancelled(CancellationToken? token) {
  token?.throwIfCancelled();
}
