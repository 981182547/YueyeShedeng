import 'package:flutter_test/flutter_test.dart';
import 'package:smart_knob_app/features/ota/fls32_release.dart';
import 'package:smart_knob_app/ble/protocol.dart';

void main() {
  const base = 'fls32-1.0.0-rc16', next = 'fls32-1.0.0-rc17';
  final valid = {
    'board': 'fls32',
    'current': base,
    'has_update': true,
    'layout': 'fls32-ota-ab-5e-v1',
    'version': next,
    'sha256': 'b' * 64,
    'size': 5836800,
    'url': '/api/v1/hardware/ota/$next.bin',
  };
  test('RC version order, exact layout and signed package envelope', () {
    expect(Protocol.otaStart(), [165, 53, 0, 0]);
    expect(Fls32Release.target(valid, base), next);
    expect(
      Fls32Release.target({
        ...valid,
        'version': base,
        'has_update': false,
      }, base),
      isNull,
    );
    for (final delta in [
      {'board': 'ep50'},
      {'size': 0x5e1000},
      {'url': 'https://example.org'},
      {'current': next},
      {'version': '2.1.0'},
      {'version': base},
      {'sha256': ''},
      {'layout': 'older'},
      {'has_update': false},
      {'version': 'fls32-1.0.0-rc15'},
    ]) {
      expect(
        () => Fls32Release.target({...valid, ...delta}, base),
        throwsFormatException,
      );
    }
    expect(Fls32Release.supported('fls32-1.0.0-rc15'), isFalse);
    expect(Fls32Release.supported('fls32-1.0.0'), isTrue);
    expect(Fls32Release.supported('ep50-2.0.0'), isFalse);
  });
}
