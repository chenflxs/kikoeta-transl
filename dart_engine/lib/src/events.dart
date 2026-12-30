import 'dart:async';

/// Callback used by pipeline stages to publish progress and log events.
typedef EmitFn = void Function(String eventType, [Map<String, dynamic> payload]);

/// Append-only event stream with cursor-based long polling matching `kt/events.py`.
class EventBus {
  final List<Map<String, dynamic>> _items = [];
  final StreamController<Map<String, dynamic>> _streamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final List<Completer<void>> _waiters = [];
  bool _closed = false;

  int get cursor => _items.length;
  bool get isClosed => _closed;

  Stream<Map<String, dynamic>> get stream => _streamController.stream;

  void emit(String eventType, [Map<String, dynamic> payload = const {}]) {
    final item = <String, dynamic>{'type': eventType, ...payload};
    _items.add(item);
    if (!_streamController.isClosed) {
      _streamController.add(Map<String, dynamic>.unmodifiable(item));
    }
    _notifyWaiters();
  }

  void close() {
    _closed = true;
    _notifyWaiters();
  }

  /// Continue a resumed job without invalidating existing event cursors.
  void reopen() {
    _closed = false;
  }

  /// Return events strictly after [after], waiting up to [timeout] when none
  /// are available and the bus is still open.
  Future<Map<String, dynamic>> poll(
    int after, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final safeAfter = after < 0 ? 0 : after;
    if (safeAfter >= _items.length && !_closed && timeout > Duration.zero) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      try {
        await waiter.future.timeout(timeout, onTimeout: () {});
      } finally {
        _waiters.remove(waiter);
      }
    }
    final batch = safeAfter >= _items.length
        ? const <Map<String, dynamic>>[]
        : _items.sublist(safeAfter);
    return <String, dynamic>{
      'events': batch,
      'cursor': _items.length,
      'closed': _closed,
    };
  }

  void dispose() {
    close();
    if (!_streamController.isClosed) {
      unawaited(_streamController.close());
    }
  }

  void _notifyWaiters() {
    if (_waiters.isEmpty) return;
    final copy = List<Completer<void>>.of(_waiters);
    _waiters.clear();
    for (final waiter in copy) {
      if (!waiter.isCompleted) waiter.complete();
    }
  }
}
