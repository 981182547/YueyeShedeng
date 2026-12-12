import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/strings.dart';
import '../models/knob_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/device_picker.dart';

/// Tab 4：设备绑定、前舱 BLE 互联配对、2.4G Wi-Fi 配网、传感器阈值、OTA 与后台地址。
class DeviceScreen extends StatefulWidget {
  final AppState state;
  const DeviceScreen({super.key, required this.state});

  @override
  State<DeviceScreen> createState() => _DeviceScreenState();
}

class _DeviceScreenState extends State<DeviceScreen> {
  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final s = st.s;
    final zh = st.zh;
    final tel = st.telemetry;
    final sen = st.sensor;
    final wifi = st.wifiStatus;
    final ota = st.ota;

    final connColor = st.demoMode
        ? AppColors.cyan
        : st.canControl
        ? AppColors.online
        : st.conn == ConnState.disconnected
        ? AppColors.offline
        : AppColors.amber;
    final connLabel = st.linkLabel;
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
      children: [
        // 蓝牙连接与前舱双模 BLE 链路
        _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _CardTitle(
                icon: Icons.bluetooth_connected_rounded,
                color: AppColors.cyan,
                title: s.bleCardTitle,
                trailing: _Pill(text: connLabel, color: connColor),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: AppColors.surfaceHi,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      st.boundDeviceName,
                      style: const TextStyle(
                        color: AppColors.textHi,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'ID: ${st.boundDeviceId}'
                      '${st.deviceVersion != null ? '  ·  proto v${st.deviceVersion}' : ''}',
                      style: const TextStyle(
                        color: AppColors.textLo,
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                    if (st.statusLog.isNotEmpty ||
                        (st.isConnected && !st.canControl)) ...[
                      const SizedBox(height: 4),
                      Text(
                        st.isConnected && !st.canControl
                            ? st.controlHint
                            : st.statusLog,
                        style: const TextStyle(
                          color: AppColors.cyan,
                          fontSize: 11,
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => showDevicePicker(context, st),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                      icon: const Icon(Icons.bluetooth_searching, size: 17),
                      label: Text(
                        s.scanAndBind,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: st.isConnected
                        ? () {
                            HapticFeedback.selectionClick();
                            if (st.demoMode) {
                              st.setDemoMode(false);
                            } else {
                              st.ble?.disconnect();
                            }
                          }
                        : null,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textHi,
                      side: const BorderSide(color: AppColors.border),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    child: Text(
                      s.disconnect,
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _TelemetryTile(
                      label: s.knobBattery,
                      value: st.isConnected && tel.batteryPct != null
                          ? '${tel.batteryPct}%'
                          : '--',
                      icon: tel.charging
                          ? Icons.battery_charging_full_rounded
                          : Icons.battery_std_rounded,
                      color: !st.isConnected || tel.batteryPct == null
                          ? AppColors.textLo
                          : (tel.batteryPct! < 20
                                ? AppColors.accent
                                : AppColors.online),
                    ),
                  ),

                  if (st.testBoard) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: _TelemetryTile(
                        label: zh ? '姿态传感器' : 'Motion',
                        value: tel.hasAttitude ? (zh ? '正常' : 'Ready') : '--',
                        icon: Icons.screen_rotation_alt_rounded,
                        color: tel.hasAttitude
                            ? AppColors.online
                            : AppColors.textLo,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _TelemetryTile(
                        label: zh ? '圆屏语音' : 'Voice',
                        value: st.hardwareVoiceOnline
                            ? (zh ? '在线' : 'Online')
                            : (zh ? '离线' : 'Offline'),
                        icon: Icons.graphic_eq_rounded,
                        color: st.hardwareVoiceOnline
                            ? AppColors.online
                            : AppColors.textLo,
                      ),
                    ),
                  ] else ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: _TelemetryTile(
                        label: s.vehicleBattery,
                        value: st.isConnected && tel.vehicleVolts != null
                            ? '${tel.vehicleVolts!.toStringAsFixed(1)}V'
                            : '--',
                        icon: Icons.directions_car_filled_rounded,
                        color: !st.isConnected || tel.vehicleVolts == null
                            ? AppColors.textLo
                            : (tel.lowVehicleBattery
                                  ? AppColors.amber
                                  : AppColors.cyan),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _TelemetryTile(
                        label: s.frontLink,
                        value: !st.isConnected
                            ? '--'
                            : (tel.frontBoardLinked ? s.linked : s.unlinked),
                        icon: tel.frontBoardLinked
                            ? Icons.link_rounded
                            : Icons.link_off_rounded,
                        color: !st.isConnected
                            ? AppColors.textLo
                            : (tel.frontBoardLinked
                                  ? AppColors.online
                                  : AppColors.amber),
                      ),
                    ),
                    if (st.hasCampModule) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: _TelemetryTile(
                          label: s.rearLink,
                          value: !st.isConnected
                              ? '--'
                              : (tel.rearBoardLinked ? s.linked : s.unlinked),
                          icon: tel.rearBoardLinked
                              ? Icons.holiday_village_rounded
                              : Icons.link_off_rounded,
                          color: !st.isConnected
                              ? AppColors.textLo
                              : (tel.rearBoardLinked
                                    ? AppColors.online
                                    : AppColors.amber),
                        ),
                      ),
                    ],
                  ],
                ],
              ),
              const SizedBox(height: 10),

              if (st.testBoard)
                Material(
                  color: AppColors.surfaceHi,
                  borderRadius: BorderRadius.circular(14),
                  child: ListTile(
                    title: Text(
                      tel.knobFw,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      zh ? '灯光模拟 · 点此调平、调亮度和音量' : 'Simulated lights. Open Dials for level, display and sound.',
                      style: const TextStyle(
                        color: AppColors.textLo,
                        height: 1.5,
                        fontSize: 13,
                      ),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      st.openInstrumentPanel(true);
                      st.onNavigateTab?.call(st.hasCampModule ? 2 : 1);
                    },
                  ),
                )
              else if (st.canControl && st.synced)
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: st.isConnected
                            ? () {
                                HapticFeedback.mediumImpact();
                                st.pairFrontBoard();
                              }
                            : null,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textHi,
                          side: const BorderSide(color: AppColors.border),
                          backgroundColor: AppColors.surfaceHi,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        icon: const Icon(
                          Icons.settings_input_antenna_rounded,
                          size: 16,
                          color: AppColors.online,
                        ),
                        label: Text(
                          s.pairFront,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: st.isConnected
                            ? () {
                                HapticFeedback.mediumImpact();
                                st.pairRearBoard();
                              }
                            : null,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textHi,
                          side: const BorderSide(color: AppColors.border),
                          backgroundColor: AppColors.surfaceHi,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        icon: const Icon(
                          Icons.holiday_village_rounded,
                          size: 16,
                          color: AppColors.cyan,
                        ),
                        label: Text(
                          s.pairRear,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 2.4G Wi-Fi 配网（旋钮侧扫描）
        _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _CardTitle(
                icon: Icons.wifi_rounded,
                color: AppColors.online,
                title: s.wifiCardTitle,
                subtitle: s.wifiCardSub,
                trailing: _Pill(
                  text: _wifiStateLabel(s, wifi.state),
                  color: _wifiStateColor(wifi.state),
                ),
              ),
              const SizedBox(height: 10),
              if (wifi.ssid.isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceHi,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.router_rounded,
                        size: 16,
                        color: _wifiStateColor(wifi.state),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          wifi.ssid,
                          style: const TextStyle(
                            color: AppColors.textHi,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (wifi.ip.isNotEmpty)
                        Text(
                          '${wifi.ip}  (${wifi.rssi}dBm)',
                          style: const TextStyle(
                            color: AppColors.textLo,
                            fontSize: 10.5,
                            fontFamily: 'monospace',
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: st.wifiScanning ? null : st.triggerWifiScan,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textHi,
                        side: const BorderSide(color: AppColors.border),
                        backgroundColor: AppColors.surfaceHi,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                      icon: st.wifiScanning
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(
                              Icons.refresh_rounded,
                              size: 17,
                              color: AppColors.cyan,
                            ),
                      label: Text(
                        s.scanWifi,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => _showManualWifiDialog(context),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textHi,
                      side: const BorderSide(color: AppColors.border),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: Text(
                      zh ? '手动输入' : 'Manual',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              if (st.wifiScanResults.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.bg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < st.wifiScanResults.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        _WifiRow(
                          net: st.wifiScanResults[i],
                          connected:
                              wifi.state == WifiConnState.connected &&
                              wifi.ssid == st.wifiScanResults[i].ssid,
                          onTap: () => _showWifiPasswordDialog(
                            context,
                            st.wifiScanResults[i].ssid,
                            secured: st.wifiScanResults[i].secured,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (st.savedHotspots.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  s.savedHotspots,
                  style: const TextStyle(color: AppColors.textLo, fontSize: 11),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final h in st.savedHotspots)
                      InputChip(
                        label: Text(
                          h,
                          style: const TextStyle(
                            color: AppColors.textHi,
                            fontSize: 11.5,
                          ),
                        ),
                        backgroundColor: AppColors.surfaceHi,
                        side: const BorderSide(color: AppColors.border),
                        deleteIconColor: AppColors.textLo,
                        onPressed: () => _showWifiPasswordDialog(context, h),
                        onDeleted: () => st.removeSavedHotspot(h),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (st.vehicleOptions) ...[
          // 光敏 / 雨滴详细阈值设置
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CardTitle(
                  icon: Icons.tune_rounded,
                  color: AppColors.amber,
                  title: s.smartSensors,
                  trailing: Text(
                    '${sen.currentLux} lux',
                    style: const TextStyle(
                      color: AppColors.textLo,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.autoLight,
                        style: const TextStyle(
                          color: AppColors.textHi,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Switch(
                      value: sen.autoLightEnabled,
                      onChanged: (v) =>
                          st.updateSensor(sen.copyWith(autoLightEnabled: v)),
                    ),
                  ],
                ),
                Opacity(
                  opacity: sen.autoLightEnabled ? 1.0 : 0.45,
                  child: Column(
                    children: [
                      _SliderHeader(label: s.dayDuty, value: '${sen.dayDuty}%'),
                      Slider(
                        value: sen.dayDuty.toDouble(),
                        min: 5,
                        max: 100,
                        divisions: 19,
                        onChanged: sen.autoLightEnabled
                            ? (v) => st.updateSensor(
                                sen.copyWith(dayDuty: v.round()),
                              )
                            : null,
                      ),
                      _SliderHeader(
                        label: s.luxThreshold,
                        value: '${sen.luxThreshold} lux',
                      ),
                      Slider(
                        value: sen.luxThreshold.clamp(50, 1500).toDouble(),
                        min: 50,
                        max: 1500,
                        divisions: 29,
                        onChanged: sen.autoLightEnabled
                            ? (v) => st.updateSensor(
                                sen.copyWith(luxThreshold: v.round()),
                              )
                            : null,
                      ),
                    ],
                  ),
                ),
                const Divider(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.rainAmber,
                            style: const TextStyle(
                              color: AppColors.textHi,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            s.rainAmberSub,
                            style: const TextStyle(
                              color: AppColors.textLo,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: sen.rainAmberEnabled,
                      onChanged: (v) =>
                          st.updateSensor(sen.copyWith(rainAmberEnabled: v)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (st.canControl && st.synced && !st.testBoard) ...[
          // 固件 OTA 升级
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CardTitle(
                  icon: Icons.system_update_rounded,
                  color: AppColors.accent,
                  title: s.otaCardTitle,
                  trailing: _Pill(
                    text: 'v${tel.knobFw}',
                    color: AppColors.cyan,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  zh
                      ? '旋钮 v${tel.knobFw} · 前舱 v${tel.frontFw}'
                            '${st.hasCampModule ? ' · 车尾盒 v${tel.rearFw}' : ''}'
                      : 'Knob v${tel.knobFw} · Front v${tel.frontFw}'
                            '${st.hasCampModule ? ' · Rear v${tel.rearFw}' : ''}',
                  style: const TextStyle(
                    color: AppColors.textLo,
                    fontSize: 11.5,
                  ),
                ),
                if (ota.phase == OtaPhase.available ||
                    ota.phase == OtaPhase.downloading ||
                    ota.phase == OtaPhase.flashing ||
                    ota.phase == OtaPhase.done) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceHi,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ota.phase == OtaPhase.done
                              ? (zh
                                    ? '已升级至 v${ota.latestVersion}'
                                    : 'Updated to v${ota.latestVersion}')
                              : (zh
                                    ? '发现新版本 v${ota.latestVersion}'
                                    : 'New version v${ota.latestVersion}'),
                          style: TextStyle(
                            color: ota.phase == OtaPhase.done
                                ? AppColors.online
                                : AppColors.amber,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          zh ? ota.changelogZh : ota.changelogEn,
                          style: const TextStyle(
                            color: AppColors.textLo,
                            fontSize: 11.5,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (ota.phase == OtaPhase.upToDate) ...[
                  const SizedBox(height: 8),
                  Text(
                    s.upToDate,
                    style: const TextStyle(
                      color: AppColors.online,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (ota.phase == OtaPhase.error && ota.message.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    ota.message,
                    style: const TextStyle(
                      color: AppColors.accent,
                      fontSize: 11,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (ota.phase == OtaPhase.downloading ||
                    ota.phase == OtaPhase.flashing) ...[
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        ota.phase == OtaPhase.downloading
                            ? (zh
                                  ? '正在通过 Wi-Fi 下载固件…'
                                  : 'Downloading firmware…')
                            : (zh
                                  ? '正在写入 Flash，请勿断电…'
                                  : 'Flashing… keep power on'),
                        style: const TextStyle(
                          color: AppColors.cyan,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${ota.progress}%',
                        style: const TextStyle(
                          color: AppColors.textHi,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: ota.progress / 100.0,
                      minHeight: 7,
                      backgroundColor: AppColors.surfaceHi,
                      color: ota.phase == OtaPhase.flashing
                          ? AppColors.amber
                          : AppColors.cyan,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed:
                            ota.phase == OtaPhase.checking ||
                                ota.phase == OtaPhase.downloading ||
                                ota.phase == OtaPhase.flashing
                            ? null
                            : st.checkOtaUpdate,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textHi,
                          side: const BorderSide(color: AppColors.border),
                          backgroundColor: AppColors.surfaceHi,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        child: ota.phase == OtaPhase.checking
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(
                                s.checkUpdate,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                      ),
                    ),
                    if (ota.phase == OtaPhase.available ||
                        (!st.demoMode && st.isConnected)) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          onPressed:
                              ota.phase == OtaPhase.downloading ||
                                  ota.phase == OtaPhase.flashing
                              ? null
                              : st.startOtaUpgrade,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.accent,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                            ),
                          ),
                          child: Text(
                            s.startOta,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _CardTitle(
                icon: Icons.cloud_done_rounded,
                color: st.hardwareVoiceOnline
                    ? AppColors.online
                    : AppColors.cyan,
                title: zh ? '设备激活与绑定' : 'Activation & binding',
              ),
              const SizedBox(height: 10),
              Text(
                st.demoMode
                    ? (zh ? '演示设备' : 'Demo device')
                    : st.cloudSetupStatus,
                style: const TextStyle(color: AppColors.textHi, fontSize: 13),
              ),
              const SizedBox(height: 6),
              Text(
                zh
                    ? '连接设备并配置 Wi-Fi 后自动完成，默认角色和音色可直接使用。更换手机时，请在旋钮屏幕「设置」中选择「允许新手机」。'
                    : 'Connect your device and set up Wi-Fi. Activation is automatic. To change phones, open Settings > Allow new phone on the knob screen.',
                style: const TextStyle(color: AppColors.textLo, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (!st.testBoard) ...[
          // 硬件套装适配（纯射灯 4-Tab vs 含露营车尾盒 5-Tab）
          _Card(
            borderColor: st.hasCampModule
                ? AppColors.online.withValues(alpha: 0.45)
                : AppColors.border,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CardTitle(
                  icon: Icons.extension_rounded,
                  color: st.hasCampModule ? AppColors.online : AppColors.textLo,
                  title: s.moduleCompatTitle,
                  trailing: _Pill(
                    text: st.hasCampModule
                        ? (zh ? '射灯与露营' : 'Full kit')
                        : (zh ? '射灯' : 'Lights'),
                    color: st.hasCampModule ? AppColors.online : AppColors.cyan,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  st.hasCampModule
                      ? s.moduleCompatFull
                      : s.moduleCompatLightsOnly,
                  style: TextStyle(
                    color: st.hasCampModule
                        ? AppColors.online
                        : AppColors.textLo,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.moduleCompatSwitch,
                            style: const TextStyle(
                              color: AppColors.textHi,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            s.moduleCompatSub,
                            style: const TextStyle(
                              color: AppColors.textLo,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: st.hasCampModule,
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        st.setCampModuleEnabled(v);
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        // 模拟演示模式开关
        _Card(
          borderColor: st.demoMode
              ? AppColors.cyan.withValues(alpha: 0.6)
              : AppColors.border,
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: (st.demoMode ? AppColors.cyan : AppColors.textLo)
                      .withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.science_rounded,
                  size: 19,
                  color: st.demoMode ? AppColors.cyan : AppColors.textLo,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.demoSwitchTitle,
                      style: const TextStyle(
                        color: AppColors.textHi,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      s.demoSwitchSub,
                      style: const TextStyle(
                        color: AppColors.textLo,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: st.demoMode,
                onChanged: (v) {
                  HapticFeedback.selectionClick();
                  st.setDemoMode(v);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  String _wifiStateLabel(S s, WifiConnState st) => switch (st) {
    WifiConnState.connected => s.wifiConnected,
    WifiConnState.connecting => s.wifiConnecting,
    WifiConnState.authFailed => s.wifiAuthFail,
    WifiConnState.disconnected => s.wifiDisconnected,
  };

  Color _wifiStateColor(WifiConnState st) => switch (st) {
    WifiConnState.connected => AppColors.online,
    WifiConnState.connecting => AppColors.amber,
    WifiConnState.authFailed => AppColors.accent,
    WifiConnState.disconnected => AppColors.offline,
  };

  Future<void> _showWifiPasswordDialog(
    BuildContext context,
    String ssid, {
    bool secured = true,
  }) async {
    final st = widget.state;
    final s = st.s;
    if (!secured) {
      await st.connectWifi(ssid, '');
      return;
    }
    final pwdCtrl = TextEditingController();
    var obscure = true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text(ssid, style: const TextStyle(fontSize: 16)),
          content: TextField(
            controller: pwdCtrl,
            autofocus: true,
            obscureText: obscure,
            decoration: InputDecoration(
              hintText: s.enterWifiPwd,
              filled: true,
              fillColor: AppColors.surfaceHi,
              suffixIcon: IconButton(
                icon: Icon(
                  obscure ? Icons.visibility_off : Icons.visibility,
                  size: 18,
                ),
                onPressed: () => setLocal(() => obscure = !obscure),
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: AppColors.border),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                st.connectWifi(ssid, pwdCtrl.text);
              },
              child: Text(s.confirm),
            ),
          ],
        ),
      ),
    );
    pwdCtrl.dispose();
  }

  Future<void> _showManualWifiDialog(BuildContext context) async {
    final st = widget.state;
    final s = st.s;
    final ssidCtrl = TextEditingController();
    final pwdCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          st.zh ? '手动配置 2.4G Wi-Fi' : 'Manual 2.4G Wi-Fi',
          style: const TextStyle(fontSize: 16),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ssidCtrl,
              autofocus: true,
              decoration: InputDecoration(
                hintText: st.zh ? '输入热点名称 (SSID)' : 'Hotspot SSID',
                filled: true,
                fillColor: AppColors.surfaceHi,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: pwdCtrl,
              obscureText: true,
              decoration: InputDecoration(
                hintText: s.enterWifiPwd,
                filled: true,
                fillColor: AppColors.surfaceHi,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () {
              final ssid = ssidCtrl.text.trim();
              if (ssid.isEmpty) return;
              Navigator.pop(ctx);
              st.connectWifi(ssid, pwdCtrl.text);
            },
            child: Text(s.confirm),
          ),
        ],
      ),
    );
    ssidCtrl.dispose();
    pwdCtrl.dispose();
  }
}

class _Card extends StatelessWidget {
  final Widget child;
  final Color borderColor;

  const _Card({required this.child, this.borderColor = AppColors.border});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: child,
    );
  }
}

class _CardTitle extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  const _CardTitle({
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: AppColors.textHi,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: const TextStyle(
                    color: AppColors.textLo,
                    fontSize: 10.5,
                  ),
                ),
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  final String text;
  final Color color;

  const _Pill({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _TelemetryTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _TelemetryTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.surfaceHi,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(color: AppColors.textLo, fontSize: 10),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _WifiRow extends StatelessWidget {
  final WifiNetwork net;
  final bool connected;
  final VoidCallback onTap;

  const _WifiRow({
    required this.net,
    required this.connected,
    required this.onTap,
  });

  IconData _sigIcon(int rssi) {
    if (rssi >= -55) return Icons.wifi_rounded;
    if (rssi >= -72) return Icons.wifi_2_bar_rounded;
    return Icons.wifi_1_bar_rounded;
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(
              _sigIcon(net.rssi),
              size: 17,
              color: connected ? AppColors.online : AppColors.textLo,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                net.ssid,
                style: TextStyle(
                  color: connected ? AppColors.online : AppColors.textHi,
                  fontSize: 12.5,
                  fontWeight: connected ? FontWeight.w700 : FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              '${net.rssi} dBm',
              style: const TextStyle(
                color: AppColors.textLo,
                fontSize: 10.5,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              connected
                  ? Icons.check_circle
                  : (net.secured ? Icons.lock_outline : Icons.lock_open),
              size: 14,
              color: connected ? AppColors.online : AppColors.textLo,
            ),
          ],
        ),
      ),
    );
  }
}

class _SliderHeader extends StatelessWidget {
  final String label;
  final String value;

  const _SliderHeader({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textLo, fontSize: 12),
        ),
        Text(
          value,
          style: const TextStyle(
            color: AppColors.textHi,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
