const weatherDialId = 6;

String placeName(Map city, bool zh) =>
    (zh && (city['zh'] as String?)?.isNotEmpty == true
            ? city['zh']
            : city['name'])
        as String;

class Forecast {
  final Map<String, dynamic> data;
  final List<Map<String, dynamic>> hours;
  Forecast(this.data)
    : hours = (data['hours'] as List).cast<Map<String, dynamic>>() {
    final city = data['city'] as Map;
    if (!const ['ok', 'stale'].contains(data['state']) ||
        hours.length != 4 ||
        city['id'] is! int ||
        placeName(city, false).isEmpty ||
        data['low'] is! int ||
        data['high'] is! int) {
      throw const FormatException('weather');
    }
    for (final h in hours) {
      if (h['temp'] is! int ||
          h['humidity'] is! int ||
          h['wind'] is! int ||
          h['kind'] is! int ||
          h['kind'] < 0 ||
          h['kind'] > 8) {
        throw const FormatException('hour');
      }
    }
  }
  String place(bool zh) => placeName(data['city'], zh);
  bool get stale => data['state'] == 'stale';
  int get ttl => ((data['ttl'] as int?) ?? 1800).clamp(15, 1800).toInt();
  String condition(int index, bool zh) => (zh
      ? const ['晴', '晴夜', '多云', '阴', '雨', '雪', '雷雨', '雾', '雨夹雪']
      : const [
          'Clear',
          'Clear night',
          'Partly cloudy',
          'Overcast',
          'Rain',
          'Snow',
          'Thunderstorms',
          'Fog',
          'Sleet',
        ])[hours[index]['kind'] as int];
}
