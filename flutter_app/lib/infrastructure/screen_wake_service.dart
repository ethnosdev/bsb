import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Lease-based service responsible for keeping the screen awake.
class ScreenWakeService {
  final Set<String> _leases = <String>{};
  Future<void> _pendingOp = Future<void>.value();

  /// Whether any screen wake lease is currently held.
  bool get isAwake => _leases.isNotEmpty;

  /// Acquires a named wake-lock [lease] and enables the wake lock if needed.
  Future<void> acquire(String lease) {
    _leases.add(lease);
    return _enqueueSync();
  }

  /// Releases a named wake-lock [lease] and disables the wake lock when no
  /// leases remain.
  Future<void> release(String lease) {
    _leases.remove(lease);
    return _enqueueSync();
  }

  Future<void> _enqueueSync() {
    _pendingOp = _pendingOp.then((_) async {
      final shouldBeAwake = _leases.isNotEmpty;
      try {
        if (shouldBeAwake) {
          await WakelockPlus.enable();
        } else {
          await WakelockPlus.disable();
        }
      } catch (e) {
        debugPrint('ScreenWakeService sync error: $e');
      }
    });
    return _pendingOp;
  }
}
