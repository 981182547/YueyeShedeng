import 'dart:async';
import 'dart:io';

import 'package:smart_knob_app/models/dial_transfer.dart';

void expect(bool value, String scenario) {
  if (!value) throw StateError(scenario);
}

Future<void> flushWrites() => Future<void>.delayed(Duration.zero);

Future<void> main() async {
  final results = <(int, DialTransferResult)>[];
  var changes = 0;
  final transfer = DialTransfer(
    onChanged: () => changes++,
    onFinished: (id, result) => results.add((id, result)),
  );

  expect(transfer.start(2, () async {}), 'Start the first transfer');
  await flushWrites();
  expect(transfer.pendingDialId == 2, 'A BLE write is not a display ACK');
  expect(results.isEmpty, 'Do not report success after writing');
  var duplicateWritten = false;
  expect(
    !transfer.start(3, () async => duplicateWritten = true),
    'Reject duplicate sends while pending',
  );
  expect(!duplicateWritten, 'Do not write a duplicate request');
  transfer.acknowledge(1);
  expect(transfer.pendingDialId == 2, 'Ignore other displayed dials');
  transfer.acknowledge(2);
  transfer.acknowledge(2);
  expect(transfer.pendingDialId == null, 'Matching display ACK clears pending');
  expect(
    results.length == 1 && results.single == (2, DialTransferResult.confirmed),
    'A matching display ACK confirms exactly once',
  );
  expect(changes == 2, 'Notify the UI at start and completion');

  final oldWrite = Completer<void>();
  transfer.start(4, () => oldWrite.future);
  transfer.cancel(); // Disconnect / Demo switch / owner disposal.
  transfer.acknowledge(4);
  expect(transfer.pendingDialId == null, 'Cancel clears pending');
  expect(results.length == 1, 'A canceled request cannot confirm');
  transfer.start(5, () async {});
  oldWrite.completeError(StateError('Old connection failed'));
  await flushWrites();
  expect(transfer.pendingDialId == 5, 'Old failures cannot cancel a new send');
  expect(results.length == 1, 'Old connection failures stay canceled');
  transfer.acknowledge(5);

  transfer.start(0, () => Future.error(StateError('Write failed')));
  await flushWrites();
  expect(transfer.pendingDialId == null, 'Write failure clears pending');
  expect(results.last == (0, DialTransferResult.sendFailed), 'Report failure');
  transfer.start(1, () => throw StateError('Synchronous write failure'));
  expect(transfer.pendingDialId == null, 'Synchronous failure clears pending');
  expect(
    results.last == (1, DialTransferResult.sendFailed),
    'Catch sync errors',
  );

  final lateWrite = Completer<void>();
  transfer.start(3, () => lateWrite.future);
  transfer.acknowledge(3); // Notification may arrive before write completes.
  final count = results.length;
  lateWrite.completeError(StateError('Late write failure'));
  await flushWrites();
  expect(results.length == count, 'A late failure cannot undo a real ACK');
  transfer.cancel();

  final expired = Completer<void>();
  var timedResults = 0;
  final slowWrite = Completer<void>();
  final timed = DialTransfer(
    timeout: const Duration(milliseconds: 10),
    onChanged: () {},
    onFinished: (id, result) {
      expect(
        id == 4 && result == DialTransferResult.timedOut,
        'Timeout result',
      );
      timedResults++;
      expired.complete();
    },
  );
  timed.start(4, () => slowWrite.future);
  await expired.future.timeout(const Duration(seconds: 2));
  expect(timed.pendingDialId == null, 'Timeout covers an unfinished write');
  timed.acknowledge(4);
  slowWrite.completeError(StateError('Failure after timeout'));
  await flushWrites();
  expect(timedResults == 1, 'Late ACK/failure cannot report timeout success');
  timed.cancel();

  final canceledTimer = DialTransfer(
    timeout: const Duration(milliseconds: 5),
    onChanged: () {},
    onFinished: (_, _) => throw StateError('Canceled timer must not fire'),
  );
  canceledTimer.start(0, () async {});
  canceledTimer.cancel();
  await Future<void>.delayed(const Duration(milliseconds: 15));
  stdout.writeln('DIAL_TRANSFER_TESTS_PASSED');
}
