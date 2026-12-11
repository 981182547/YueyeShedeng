import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../ble/ble_manager.dart';
import '../state/app_state.dart';
import '../theme.dart';

Future<void> showDevicePicker(BuildContext context, AppState state) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => _DeviceSheet(state: state),
  );
}

class _DeviceSheet extends StatefulWidget {
  final AppState state;
  const _DeviceSheet({required this.state});

  @override
  State<_DeviceSheet> createState() => _DeviceSheetState();
}

class _DeviceSheetState extends State<_DeviceSheet> {
  bool _scanning = false;
  BleManager? get _ble => widget.state.ble;

  @override
  void initState() {
    super.initState();
    _ble?.onScanUpdate = () {
      if (mounted) setState(() {});
    };
    if (!widget.state.demoMode) _scan();
  }

  @override
  void dispose() {
    _ble?.onScanUpdate = null;
    super.dispose();
  }

  Future<void> _scan() async {
    final ble = _ble;
    if (ble == null) return;
    setState(() => _scanning = true);
    await ble.startScan();
    if (mounted) setState(() => _scanning = false);
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final s = st.s;
    final ble = _ble;

    final list = [...(ble?.scanResults ?? <ScanResult>[])]..sort((a, b) {
        final pa = BleManager.isSupportedDevice(a) ? 0 : 1;
        final pb = BleManager.isSupportedDevice(b) ? 0 : 1;
        if (pa != pb) return pa - pb;
        final na = a.device.platformName.isEmpty ? 1 : 0;
        final nb = b.device.platformName.isEmpty ? 1 : 0;
        if (na != nb) return na - nb;
        return b.rssi.compareTo(a.rssi);
      });

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  s.pickDevice,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textHi,
                  ),
                ),
                const Spacer(),
                if (ble != null && ble.isConnected && !st.demoMode)
                  TextButton(
                    onPressed: () {
                      ble.disconnect();
                      Navigator.pop(context);
                    },
                    child: Text(s.disconnect,
                        style: const TextStyle(color: AppColors.accent)),
                  ),
                if (_scanning)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    tooltip: s.rescan,
                    onPressed: () {
                      if (st.demoMode) st.setDemoMode(false);
                      _scan();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 6),
            // 快捷演示设备入口（支持一键切换「纯射灯」与「全套露营」两种客户演示）
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: AppColors.cyan.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: st.demoMode
                      ? AppColors.cyan
                      : AppColors.cyan.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.play_circle_fill,
                          color: AppColors.cyan, size: 19),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          st.zh
                              ? '模拟演示入口（无需硬件）'
                              : 'Virtual Demo (No Hardware Needed)',
                          style: const TextStyle(
                            color: AppColors.textHi,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            st.setDemoMode(true, withCamp: false);
                            Navigator.pop(context);
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.textHi,
                            backgroundColor: st.demoMode && !st.hasCampModule
                                ? AppColors.cyan.withValues(alpha: 0.22)
                                : AppColors.surface,
                            side: BorderSide(
                              color: st.demoMode && !st.hasCampModule
                                  ? AppColors.cyan
                                  : AppColors.border,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                          child: Text(
                            st.zh ? '纯射灯版 (4 Tab)' : 'Lights Only (4-Tab)',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            st.setDemoMode(true, withCamp: true);
                            Navigator.pop(context);
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.textHi,
                            backgroundColor: st.demoMode && st.hasCampModule
                                ? AppColors.cyan.withValues(alpha: 0.22)
                                : AppColors.surface,
                            side: BorderSide(
                              color: st.demoMode && st.hasCampModule
                                  ? AppColors.cyan
                                  : AppColors.border,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                          child: Text(
                            st.zh ? '射灯+露营版 (5 Tab)' : 'Lights + Camp (5-Tab)',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.45,
              ),
              child: list.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Text(
                        _scanning ? s.scanningShort : s.noDeviceFound,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: AppColors.textLo, fontSize: 13),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: list.length,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1, color: AppColors.border),
                      itemBuilder: (_, i) => _tile(list[i], s, st),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(ScanResult r, dynamic s, AppState st) {
    final ours = BleManager.isSupportedDevice(r);
    final name = r.device.platformName.isEmpty
        ? (r.advertisementData.advName.isEmpty
            ? s.unknownDevice as String
            : r.advertisementData.advName)
        : r.device.platformName;

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        ours ? Icons.radio_button_checked : Icons.bluetooth,
        color: ours ? AppColors.accent : AppColors.textLo,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.textHi),
            ),
          ),
          if (ours)
            Container(
              margin: const EdgeInsets.only(left: 8),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                s.spotlightBadge as String,
                style: const TextStyle(fontSize: 10, color: AppColors.accent),
              ),
            ),
        ],
      ),
      subtitle: Text(
        '${r.device.remoteId.str}   ${r.rssi} dBm',
        style: const TextStyle(fontSize: 11.5, color: AppColors.textLo),
      ),
      onTap: () {
        if (st.demoMode) st.setDemoMode(false);
        Navigator.pop(context);
        st.ble?.connectTo(r.device);
      },
    );
  }
}
