import 'dart:async';
import 'dart:math';

import '../../models/device_status.dart';
import '../api/device_api.dart';

/// Sends the server how full the wearable's memory and microSD got, at most every
/// [interval]: the peaks since the last report, so a card filled and emptied in between
/// still counts. A failed report is kept and sent with the next.
final class BufferReport {
  BufferReport({
    required BufferReportApi api,
    required Stream<DeviceStatus> statuses,
    DateTime Function()? clock,
    this.interval = const Duration(minutes: 15),
  })  : _api = api,
        _clock = clock ?? DateTime.now {
    _subscription = statuses.listen(_onStatus);
  }

  final BufferReportApi _api;
  final DateTime Function() _clock;
  final Duration interval;
  late final StreamSubscription<DeviceStatus> _subscription;

  int? _memoryKb;
  int _dropped = 0;
  MicroSd? _card;
  DateTime? _sentAt;
  bool _sending = false;

  void _onStatus(DeviceStatus status) {
    // No wearable has spoken to this phone: nothing to report
    if (status.protocolVersion == null) return;
    final card = status.microSd;
    final pendingKb = card?.pendingKb ?? 0;
    // The wearable's buffered bytes include what waits on the card
    _memoryKb =
        max(_memoryKb ?? 0, max(0, status.bufferBytes ~/ 1024 - pendingKb));
    _dropped = max(_dropped, status.droppedSegments);
    if (card != null) {
      final seen = _card;
      _card = seen == null ? card : _merge(seen, card);
    }
    final now = _clock();
    final sentAt = _sentAt;
    if (_sending || (sentAt != null && now.difference(sentAt) < interval)) {
      return;
    }
    unawaited(_send(now));
  }

  Future<void> _send(DateTime now) async {
    final memoryKb = _memoryKb;
    if (memoryKb == null) return;
    final dropped = _dropped;
    final card = _card;
    // Statuses during the request count toward the next report
    _memoryKb = null;
    _dropped = 0;
    _card = null;
    _sending = true;
    // Tried or not, the next waits the interval: a server away is not asked every status
    _sentAt = now;
    try {
      await _api.reportBuffer(memoryKb: memoryKb, dropped: dropped, card: card);
    } catch (_) {
      // Kept: the peaks go with the next report
      _memoryKb = max(_memoryKb ?? 0, memoryKb);
      _dropped = max(_dropped, dropped);
      final seen = _card;
      _card =
          card == null || seen == null ? (seen ?? card) : _merge(seen, card);
    } finally {
      _sending = false;
    }
  }

  /// The fuller of two readings of the card.
  static MicroSd _merge(MicroSd a, MicroSd b) => MicroSd(
        inUse: a.inUse || b.inUse,
        totalMb: b.totalMb,
        freeMb: min(a.freeMb, b.freeMb),
        pendingKb: max(a.pendingKb, b.pendingKb),
      );

  Future<void> dispose() => _subscription.cancel();
}
