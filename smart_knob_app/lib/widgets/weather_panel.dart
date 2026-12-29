import 'dart:async';

import 'package:flutter/material.dart';

import '../models/weather.dart';
import '../state/app_state.dart';
import '../theme.dart';

class WeatherPanel extends StatelessWidget {
  final AppState state;
  const WeatherPanel(this.state, {super.key});

  Future<void> _select(BuildContext context) async {
    final id = state.boundDeviceId;
    final result = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (_) => _CityPicker(state, id),
    );
    if (result == null || id != state.boundDeviceId || !state.weatherReady) {
      return;
    }
    if (result == 0) {
      await state.refreshWeather(clear: true);
    } else {
      await state.refreshWeather(cityId: result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = state.zh;
    final f = state.forecast;
    final height = state.altitude.metres;
    String label(String cn, String en) => zh ? cn : en;
    final hint = !state.altitudeEnabled
        ? label(
            '用手机精确定位获取海拔。仅在前台通过蓝牙同步高度，不上传经纬度。',
            'Use precise location in the foreground. Only altitude is shared over Bluetooth, never coordinates.',
          )
        : switch (state.altitude.issue) {
            'denied' => label(
              '请在手机设置中允许使用期间的精确定位',
              'Allow precise location while using the app.',
            ),
            'disabled' => label('请开启手机定位服务', 'Turn on location services.'),
            'unavailable' => label(
              '手机暂时无法提供海拔',
              'Altitude unavailable on this phone.',
            ),
            'link' => label('蓝牙正在重试', 'Retrying Bluetooth transfer.'),
            'weak' => label(
              '暂无可靠海拔，请到开阔处再试',
              'No reliable altitude. Try an open area.',
            ),
            _ =>
              height == null
                  ? label('正在获取当前位置的海拔…', 'Waiting for a reliable altitude…')
                  : label(
                      '来自手机定位，与天气城市无关。请保持 App 在前台。',
                      'From your phone, independent of the weather city. Keep the app open.',
                    ),
          };
    final enabled = state.weatherReady && !state.weatherBusy;
    final note = !state.isConnected
        ? (zh ? '连接设备后可选择城市' : 'Connect your dial to choose a city.')
        : !state.weatherCapable && state.isEp50
        ? (zh ? '请更新方屏固件以使用天气' : 'Update the display firmware for weather.')
        : !state.weatherCapable
        ? (zh
              ? '天气表盘需要 FLS32 RC11 或更新版本'
              : 'Weather requires FLS32 RC11 or later.')
        : !state.weatherReady
        ? (zh
              ? '城市天气需要在设备页完成联网和绑定'
              : 'City weather needs network setup and binding in Device.')
        : state.weatherError ??
              (f?.stale == true
                  ? (zh
                        ? '更新延迟，正在显示上次预报'
                        : 'Update delayed. Showing last forecast.')
                  : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  foregroundColor: AppColors.cyan,
                ),
                onPressed: enabled ? () => _select(context) : null,
                icon: const Icon(Icons.location_city_outlined),
                label: Text(
                  f == null
                      ? (zh ? '选择城市' : 'Choose city')
                      : (zh ? '更换城市' : 'Change city'),
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (state.weatherBusy)
              const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              IconButton(
                onPressed: enabled ? () => state.refreshWeather() : null,
                tooltip: zh ? '刷新并同步' : 'Refresh and sync',
                icon: const Icon(Icons.refresh_rounded),
              ),
          ],
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(note, style: const TextStyle(color: AppColors.textLo)),
          ),
        if (state.canShareAltitude)
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(
                label('当前海拔', 'Current altitude') +
                    (height == null ? '' : '    $height m'),
              ),
              subtitle: Text(
                hint,
                style: const TextStyle(color: AppColors.textLo, fontSize: 12),
              ),
              value: state.altitudeEnabled,
              onChanged: state.setAltitude,
            ),
          )
        else if (state.canControl && state.weatherCapable)
          Text(
            label(
              '更新屏幕固件后可同步当前海拔',
              'Update display firmware for live altitude.',
            ),
            style: const TextStyle(color: AppColors.textLo, fontSize: 12),
          ),
        if (f != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                for (int i = 0; i < 4; ++i)
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          i == 0 ? (zh ? '现在' : 'Now') : '+${i * 3} h',
                          style: const TextStyle(
                            color: AppColors.textLo,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          "${f.hours[i]['temp']}°",
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            f.condition(i, zh),
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.cyan,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(zh ? '天气数据来源' : 'Weather data sources'),
              content: SingleChildScrollView(
                child: SelectableText(
                  zh
                      ? '按所选城市中心提供逐小时预报，温度单位为摄氏度。城市天气无需定位。\n\n预报来自 MET Norway，已精简并换算。\nhttps://api.met.no/weatherapi/locationforecast/2.0/\n\n城市索引改编自 GeoNames。\nhttps://www.geonames.org/\n\nCC BY 4.0\nhttps://creativecommons.org/licenses/by/4.0/'
                      : 'Hourly forecasts for the selected city center in °C. City weather does not require location.\n\nAdapted from MET Norway\nhttps://api.met.no/weatherapi/locationforecast/2.0/\n\nCity index adapted from GeoNames\nhttps://www.geonames.org/\n\nCC BY 4.0\nhttps://creativecommons.org/licenses/by/4.0/',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(zh ? '关闭' : 'Close'),
                ),
              ],
            ),
          ),
          child: const Text(
            'MET Norway · GeoNames · CC BY 4.0',
            style: TextStyle(color: AppColors.textLo, fontSize: 11),
          ),
        ),
      ],
    );
  }
}

class _CityPicker extends StatefulWidget {
  final AppState app;
  final String deviceId;
  const _CityPicker(this.app, this.deviceId);
  @override
  State<_CityPicker> createState() => _CityPickerState();
}

class _CityPickerState extends State<_CityPicker> {
  Timer? debounce;
  int revision = 0;
  List<Map<String, dynamic>> results = [];
  bool busy = false, failed = false, empty = true;
  void search(String value) {
    final query = value.trim();
    final current = ++revision;
    debounce?.cancel();
    setState(() {
      empty = query.isEmpty;
      busy = !empty;
      failed = false;
      results = [];
    });
    if (empty) return;
    debounce = Timer(const Duration(milliseconds: 320), () async {
      final app = widget.app;
      if (!app.weatherReady || widget.deviceId != app.boundDeviceId) {
        if (mounted) Navigator.pop(context);
        return;
      }
      try {
        final matches = await app.api.cities(widget.deviceId, query);
        if (mounted && current == revision) {
          setState(() {
            results = matches;
            busy = false;
          });
        }
      } catch (_) {
        if (mounted && current == revision) {
          setState(() {
            failed = true;
            busy = false;
          });
        }
      }
    });
  }

  @override
  void dispose() {
    debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.app.zh;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          0,
          18,
          MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: FractionallySizedBox(
          heightFactor: .86,
          child: Column(
            children: [
              TextField(
                autofocus: true,
                onChanged: search,
                maxLength: 64,
                decoration: InputDecoration(
                  counterText: '',
                  prefixIcon: const Icon(Icons.search),
                  hintText: zh ? '输入城市名或拼音，如成都' : 'Search for a city',
                ),
              ),
              if (busy) const LinearProgressIndicator(),
              Expanded(
                child: ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    if (!busy && results.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 22),
                        child: Text(
                          failed
                              ? (zh
                                    ? '搜索失败，请检查网络和服务器版本'
                                    : 'Check your connection and server version.')
                              : empty
                              ? (zh
                                    ? '手动选择城市，无需定位权限'
                                    : 'Choose a city without sharing your location.')
                              : (zh
                                    ? '未找到，试试附近城市或英文名称'
                                    : 'Try a nearby city or its English name.'),
                          style: const TextStyle(color: AppColors.textLo),
                        ),
                      ),
                    for (final city in results)
                      ListTile(
                        leading: const Icon(Icons.location_on_outlined),
                        title: Text(placeName(city, zh)),
                        subtitle: Text(
                          [
                            if (zh && city['zh'] != '') city['name'],
                            city['region'],
                            city['country'],
                          ].where((v) => v != '').join(' · '),
                        ),
                        onTap: () => Navigator.pop(context, city['id'] as int),
                      ),
                    if (empty &&
                        (widget.app.forecast != null ||
                            widget.app.weatherError != null))
                      ListTile(
                        leading: const Icon(Icons.location_off_outlined),
                        title: Text(zh ? '清除已选城市' : 'Clear saved city'),
                        onTap: () => Navigator.pop(context, 0),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
