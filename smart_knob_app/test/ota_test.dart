import 'package:flutter_test/flutter_test.dart';
import 'package:smart_knob_app/features/ota/display_release.dart';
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
  test('EP50 rejects wrong board, layout, slot size and rollback', () {
    const ep = DisplayRelease.ep50;
    const installed = 'ep50-0.1.3', update = 'ep50-0.1.4';
    final manifest = {
      ...valid, 'current': installed, 'version': update, 'board': 'ep50',
      'layout': 'ep50-ota-ab-70-v1', 'size': 0x700000,
      'url': '/api/v1/hardware/ota/$update.bin',
    };
    expect(ep.target(manifest, installed), update);
    expect(ep.supported('ep50-0.1.2'), isFalse);
    expect(ep.supported('ep50-0.1.3-rc2'), isFalse);
    expect(ep.newer(installed, 'ep50-0.1.12'), isTrue);
    expect(ep.newer(installed, next), isFalse);
    for (final delta in [
      {'board': 'fls32'}, {'version': next}, {'layout': valid['layout']},
      {'size': 0x701000}, {'version': installed}, {'version': 'ep50-0.1.2'},
      {'url': valid['url']}, {'current': base},
    ]) {
      expect(() => ep.target({...manifest, ...delta}, installed), throwsFormatException);
    }
    expect(() => DisplayRelease.fls32.target(manifest, base), throwsFormatException);
  });

  test('RC version order, exact layout and signed package envelope', () {
    expect(Protocol.otaStart(), [165, 53, 0, 0]);
    expect(DisplayRelease.fls32.target(valid, base), next);
    expect(
      DisplayRelease.fls32.target({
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
        () => DisplayRelease.fls32.target({...valid, ...delta}, base),
        throwsFormatException,
      );
    }
    expect(DisplayRelease.fls32.supported('fls32-1.0.0-rc15'), isFalse);
    expect(DisplayRelease.fls32.supported('fls32-1.0.0'), isTrue);
    expect(DisplayRelease.fls32.supported('ep50-2.0.0'), isFalse);
  });
}
