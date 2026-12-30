/// FLS32 and EP50 do not share a firmware line or a flash layout.
enum DisplayRelease {
  fls32('fls32-1.0.0-rc16', 'fls32-ota-ab-5e-v1', 0x5e0000),
  ep50('ep50-0.1.3', 'ep50-ota-ab-70-v1', 0x700000);

  const DisplayRelease(this.minimum, this.layout, this.capacity);
  final String minimum, layout;
  final int capacity;
  static final _pattern = RegExp(
    r'^(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})(?:-rc([1-9][0-9]{0,3}))?$',
  );

  int _rank(String version) {
    if (!version.startsWith('$name-')) return -1;
    final suffix = version.substring(name.length + 1);
    final match = _pattern.firstMatch(suffix);
    if (match == null || match.end != suffix.length) return -1;
    var rank = 0;
    for (var i = 1; i <= 4; i++) {
      rank = rank * 10001 + int.parse(match[i] ?? '10000');
    }
    return rank;
  }

  bool supported(String version) =>
      _rank(version) >= _rank(minimum);

  bool newer(String current, String next) =>
      supported(current) && _rank(next) > _rank(current);

  String? target(Map<String, dynamic> data, String current) {
    final next = data['version'];
    if (!supported(current) ||
        data['current'] != current ||
        data['board'] != name ||
        next is! String) {
      throw const FormatException('Unexpected device or server version');
    }
    if (data['has_update'] == false && next == current) return null;
    final size = data['size'];
    if (data['has_update'] != true ||
        _rank(next) <= _rank(current) ||
        data['layout'] != layout ||
        data['url'] != '/api/v1/hardware/ota/$next.bin' ||
        size is! int ||
        size < 8192 ||
        size > capacity ||
        size % 4096 != 0 ||
        data['sha256'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(data['sha256'])) {
      throw const FormatException('Incompatible firmware package');
    }
    return next;
  }
}
