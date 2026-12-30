/// FLS32 and EP50 do not share a firmware line or a flash layout.
abstract final class Fls32Release {
  static final _pattern = RegExp(
    r'^fls32-(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})(?:-rc([1-9][0-9]{0,3}))?$',
  );

  static int _rank(String version) {
    final match = _pattern.firstMatch(version);
    if (match == null) return -1;
    var rank = 0;
    for (var i = 1; i <= 4; i++) {
      rank = rank * 10001 + int.parse(match[i] ?? '10000');
    }
    return rank;
  }

  static bool supported(String version) =>
      _rank(version) >= _rank('fls32-1.0.0-rc16');

  static String? target(Map<String, dynamic> data, String current) {
    final next = data['version'];
    if (!supported(current) ||
        data['current'] != current ||
        data['board'] != 'fls32' ||
        next is! String) {
      throw const FormatException('Unexpected device or server version');
    }
    if (data['has_update'] == false && next == current) return null;
    final size = data['size'];
    if (data['has_update'] != true ||
        _rank(next) <= _rank(current) ||
        data['layout'] != 'fls32-ota-ab-5e-v1' ||
        data['url'] != '/api/v1/hardware/ota/$next.bin' ||
        size is! int ||
        size < 8192 ||
        size > 0x5e0000 ||
        size % 4096 != 0 ||
        data['sha256'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(data['sha256'])) {
      throw const FormatException('Incompatible FLS32 package');
    }
    return next;
  }
}
