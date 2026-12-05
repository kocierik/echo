import 'dart:async';

import 'package:echo_app/models/device_status.dart';
import 'package:echo_app/services/api/device_api.dart';
import 'package:echo_app/services/device/buffer_report.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Api implements BufferReportApi {
  final reports = <Map<String, Object?>>[];
  bool fail = false;

  @override
  Future<void> reportBuffer({
    required int memoryKb,
    required int dropped,
    MicroSd? card,
  }) async {
    if (fail) throw Exception('offline');
    reports.add({
      'memory': memoryKb,
      'dropped': dropped,
      'free': card?.freeMb,
      'pending': card?.pendingKb,
    });
  }
}

DeviceStatus _status({int bytes = 0, int dropped = 0, MicroSd? card}) =>
    DeviceStatus(
      connectionState: DeviceConnectionState.listening,
      protocolVersion: 5,
      bufferBytes: bytes,
      droppedSegments: dropped,
      microSd: card,
    );

MicroSd _card({required int free, required int pending}) =>
    MicroSd(inUse: true, totalMb: 30000, freeMb: free, pendingKb: pending);

void main() {
  late StreamController<DeviceStatus> statuses;
  late _Api api;
  late DateTime now;
  late BufferReport report;

  setUp(() {
    statuses = StreamController<DeviceStatus>();
    api = _Api();
    now = DateTime(2026, 12, 5, 12);
    report =
        BufferReport(api: api, statuses: statuses.stream, clock: () => now);
  });

  tearDown(() => report.dispose());

  Future<void> send(DeviceStatus status) async {
    statuses.add(status);
    await pumpEventQueue();
  }

  test('reports at once, then the peaks of each interval', () async {
    // 3 MB buffered, 1 MB of it on the card: 2 MB in the wearable's memory
    await send(_status(
        bytes: 3 * 1024 * 1024, card: _card(free: 29000, pending: 1024)));
    expect(api.reports, [
      {'memory': 2048, 'dropped': 0, 'free': 29000, 'pending': 1024},
    ]);

    // Fuller then emptier within the interval: only the peaks, once it has passed
    await send(_status(
        bytes: 6 * 1024 * 1024,
        dropped: 1,
        card: _card(free: 28000, pending: 4096)));
    await send(
        _status(bytes: 0, dropped: 1, card: _card(free: 29900, pending: 0)));
    expect(api.reports, hasLength(1));
    now = now.add(const Duration(minutes: 15));
    await send(
        _status(bytes: 0, dropped: 1, card: _card(free: 29900, pending: 0)));
    expect(api.reports.last,
        {'memory': 2048, 'dropped': 1, 'free': 28000, 'pending': 4096});
  });

  test('a failed report is sent with the next', () async {
    api.fail = true;
    await send(_status(bytes: 500 * 1024));
    api.fail = false;
    now = now.add(const Duration(minutes: 15));
    await send(_status(bytes: 0));
    expect(api.reports, [
      {'memory': 500, 'dropped': 0, 'free': null, 'pending': null},
    ]);
  });

  test('no wearable ever seen: nothing is sent', () async {
    await send(
        const DeviceStatus(connectionState: DeviceConnectionState.unpaired));
    expect(api.reports, isEmpty);
  });
}
