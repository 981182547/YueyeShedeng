import 'dart:async';

enum DialTransferResult { confirmed, timedOut, sendFailed }

/// A BLE write only starts the transfer; rendered-dial telemetry confirms it.
class DialTransfer {
  final Duration timeout;
  final void Function() onChanged;
  final void Function(int dialId, DialTransferResult result) onFinished;

  DialTransfer({
    this.timeout = const Duration(seconds: 8),
    required this.onChanged,
    required this.onFinished,
  });

  int? get pendingDialId => _pendingDialId;
  int? _pendingDialId;
  Timer? _timer;
  int _generation = 0;

  bool start(int dialId, Future<void> Function() write) {
    if (_pendingDialId != null) return false;
    _pendingDialId = dialId;
    final generation = ++_generation;
    _timer = Timer(timeout, () => _finish(DialTransferResult.timedOut));
    onChanged();
    unawaited(_write(write, generation));
    return true;
  }

  Future<void> _write(Future<void> Function() write, int generation) async {
    try {
      await write();
    } catch (_) {
      // An old write can fail after disconnect, timeout, or a newer request.
      if (generation == _generation) _finish(DialTransferResult.sendFailed);
    }
  }

  void acknowledge(int dialId) {
    if (dialId == _pendingDialId) _finish(DialTransferResult.confirmed);
  }

  void _finish(DialTransferResult result) {
    final id = _pendingDialId;
    if (id == null) return;
    cancel();
    onFinished(id, result);
    onChanged();
  }

  /// The owner notifies listeners when resetting the connection or disposing.
  void cancel() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _pendingDialId = null;
  }
}
