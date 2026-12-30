import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/display_settings.dart';
import '../../widgets/weather_panel.dart';
import 'controller.dart';
import 'photos/photo.dart';

const _palettes = [
  [Color(0xff183a52), Color(0xff09111d)],
  [Color(0xff603627), Color(0xff18101a)],
  [Color(0xff18453d), Color(0xff081b23)],
];

class Ep50Desktop extends StatefulWidget {
  final AppState state;
  const Ep50Desktop(this.state, {super.key});
  @override
  State<Ep50Desktop> createState() => _DesktopState();
}

class _DesktopState extends State<Ep50Desktop> with WidgetsBindingObserver {
  AppState get st => widget.state;
  bool get zh => st.zh;
  int? choice;
  int? previewSlot;
  Uint8List? preview;
  bool preparing = false;
  String msg(String cn, String en) => zh ? cn : en;
  String title(int n) => n < 3
      ? (zh ? ['极夜', '赤岩', '松林'] : ['Polar', 'Mesa', 'Pine'])[n]
      : msg('照片 ${n - 2}', 'Photo ${n - 2}');
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    previewSlot = st.ep50.selected;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = st.ep50;
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) &&
        c.uploading &&
        !c.committing &&
        !c.paused) {
      c.pause();
    }
  }

  void note(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } on Ep50Rejection catch (e) {
      note(switch (e.status) {
        2 => msg('传输已过期，请重新发送照片。', 'Transfer expired. Send the photo again.'),
        3 => msg(
          '方屏无法读取照片，请重新选择。',
          'Photo could not be read. Choose it again.',
        ),
        4 => msg(
          '方屏存储出错，请检查屏内照片。',
          'Storage error. Check photos on the display.',
        ),
        5 => msg('小北正在对话，请结束后重试。', 'Finish voice chat and try again.'),
        6 => msg(
          '罗盘暂不可用，请检查校准和磁场。',
          'Compass unavailable. Check calibration and magnetic interference.',
        ),
        _ => msg(
          '方屏无法处理此操作，请检查固件版本。',
          'Unsupported operation. Check the display firmware.',
        ),
      });
    } catch (e) {
      if (mounted) {
        note(
          msg(
            '设备未确认，请检查连接并在语音结束后重试。',
            'No confirmation. Check the connection and finish voice chat before retrying.',
          ),
        );
      }
    }
  }

  Future<void> photo(int slot) async {
    final session = st.ep50.session;
    bool valid() => mounted && session == st.ep50.session && st.canControl;
    setState(() => preparing = true);
    try {
      final image = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2560,
        maxHeight: 2560,
        requestFullMetadata: false,
      );
      if (image == null || !valid()) return;
      final bytes = await image.readAsBytes();
      if (!mounted || !valid()) return;
      final crop = await Navigator.of(context).push<(double, double, double)>(
        MaterialPageRoute(builder: (_) => _Crop(bytes, zh)),
      );
      if (crop == null || !valid()) return;
      final result = await compute(encodeWallpaper, (
        bytes,
        crop.$1,
        crop.$2,
        crop.$3,
      ));
      if (!valid()) return;
      setState(() {
        choice = previewSlot = slot;
        preview = result;
      });
    } catch (_) {
      if (mounted) {
        note(
          msg(
            '无法读取这张照片，试试 JPG 或 PNG。',
            'Unable to read photo. Try a JPG or PNG.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> change(int slot, {bool delete = false}) async {
    final c = st.ep50;
    final session = c.session;
    final upload = preview != null && slot == previewSlot && !delete;
    if (delete || (upload && (c.slots & (1 << (slot - 3))) != 0)) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            delete
                ? msg('删除屏内照片？', 'Delete stored photo?')
                : msg('替换屏内照片？', 'Replace stored photo?'),
          ),
          content: Text(title(slot)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(msg('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(msg('确认', 'Confirm')),
            ),
          ],
        ),
      );
      if (yes != true || !mounted || session != c.session) return;
    }
    await run(() async {
      if (upload) {
        if (!await c.upload(preview!, slot)) return;
      } else {
        await c.select(slot, delete: delete);
      }
      if (mounted && session == c.session) {
        note(
          delete
              ? msg('照片已删除', 'Photo deleted')
              : msg('方屏已确认更换壁纸', 'Wallpaper confirmed by display'),
        );
        setState(() {
          if ((delete || upload) && slot == previewSlot) {
            preview = null;
            previewSlot = null;
          }
          choice = null;
        });
      }
    });
  }

  Future<void> reference() async {
    final session = st.ep50.session;
    int? degrees;
    final ref = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(msg('实际车头方向', 'Known vehicle heading')),
        content: TextField(
          autofocus: true,
          keyboardType: TextInputType.number,
          onChanged: (v) => degrees = int.tryParse(v),
          decoration: InputDecoration(
            hintText: msg('0–359°，正北为 0°', '0–359°, north is 0°'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(msg('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () {
              if (degrees != null && degrees! >= 0 && degrees! < 360) {
                Navigator.pop(ctx, degrees);
              }
            },
            child: Text(msg('校正', 'Set')),
          ),
        ],
      ),
    );
    if (ref != null && mounted && session == st.ep50.session) {
      await run(() => st.ep50.calibrate(2, ref));
    }
  }

  Widget section(String title, Widget child) => Container(
    padding: const EdgeInsets.all(16),
    margin: const EdgeInsets.only(bottom: 14),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
        ),
        const SizedBox(height: 14),
        Material(type: MaterialType.transparency, child: child),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final c = st.ep50;
    final heading = c.freshHeading;
    final cardinal = heading == null
        ? ''
        : (zh
              ? const ['北', '东北', '东', '东南', '南', '西南', '西', '西北']
              : const [
                  'N',
                  'NE',
                  'E',
                  'SE',
                  'S',
                  'SW',
                  'W',
                  'NW',
                ])[((heading + 22) ~/ 45) % 8];
    final enabled = st.canControl && !c.busy && !preparing;
    final slot = choice ?? c.selected;
    final custom = slot >= 3;
    final stored = custom && (c.slots & (1 << (slot - 3))) != 0;
    final hasPhoto = preview != null && slot == previewSlot;
    final magnetic = zh
        ? ['未检测到地磁', '尚未校准', '请缓慢翻转设备', '磁场或姿态异常', '磁北参考', '采样不足，请重试']
        : [
            'No sensor',
            'Not calibrated',
            'Rotate slowly on all axes',
            'Magnetic or tilt interference',
            'Magnetic heading',
            'Try calibration again',
          ];
    final now = TimeOfDay.now().format(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
      children: [
        Text(
          'EP50   /   854 × 480',
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(color: AppColors.cyan, letterSpacing: 1.2),
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: AspectRatio(
            aspectRatio: 854 / 480,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: _palettes[custom ? 0 : slot],
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasPhoto)
                    Image.memory(preview!, fit: BoxFit.cover)
                  else if (!custom)
                    const CustomPaint(painter: _Rings())
                  else
                    Center(
                      child: Icon(
                        stored
                            ? Icons.photo_outlined
                            : Icons.add_photo_alternate_outlined,
                        size: 44,
                        color: Colors.white38,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 32,
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black45,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        textDirection: c.style.isOdd
                            ? TextDirection.rtl
                            : TextDirection.ltr,
                        children: [
                          Expanded(
                            child: Center(
                              child: FittedBox(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      now,
                                      style: const TextStyle(
                                        fontSize: 32,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (st.altitude.metres != null)
                                      Text(
                                        "${msg('当前海拔', 'Altitude')}   ${st.altitude.metres} m",
                                        style: const TextStyle(
                                          fontSize: 14,
                                          color: AppColors.cyan,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      if (c.mag != 0)
                            Expanded(
                              child: Center(
                                child: Text(
                                  heading == null
                                      ? msg('罗盘', 'Compass')
                                      : '$heading°',
                                  style: const TextStyle(
                                    fontSize: 20,
                                    color: AppColors.online,
                                  ),
                                ),
                              ),
                            )
                      else
                        const Spacer(),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 18,
                    top: 9,
                    child: Text(
                      'RIDGEDIAL     /     ${title(slot)}',
                      style: const TextStyle(fontSize: 11, letterSpacing: 1.1),
                    ),
                  ),
                  if (c.style & 2 != 0) const ColoredBox(color: Colors.black38),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        section(
          msg('壁纸', 'Wallpaper'),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 7,
                runSpacing: 4,
                children: [
                  for (int i = 0; i < 6; i++)
                    ChoiceChip(
                      label: Text(title(i)),
                      selected: slot == i,
                      avatar: i == c.selected
                          ? const Icon(Icons.check_circle, size: 17)
                          : i >= 3 && (c.slots & (1 << (i - 3))) == 0
                          ? const Icon(Icons.add, size: 16)
                          : null,
                      showCheckmark: false,
                      onSelected: !enabled
                          ? null
                          : (_) => setState(() => choice = i),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                !st.canControl
                    ? msg('请先在设备页完成绑定。', 'Complete binding in Device.')
                    : stored && !hasPhoto
                    ? msg(
                        '照片已保存在屏内，手机不回读原图。',
                        'Stored on the display. No photo is downloaded.',
                      )
                    : msg(
                        '选中的照片只通过蓝牙发送到此屏幕。',
                        'Selected photos stay between this phone and display.',
                      ),
                style: const TextStyle(color: AppColors.textLo, fontSize: 13),
              ),
              if (custom)
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.photo_library_outlined),
                      onPressed: !enabled ? null : () => photo(slot),
                      label: Text(msg('选择照片', 'Pick photo')),
                    ),
                    if (stored)
                      TextButton(
                        onPressed: !enabled
                            ? null
                            : () => change(slot, delete: true),
                        child: Text(msg('删除', 'Delete')),
                      ),
                  ],
                ),
              if (preparing) const LinearProgressIndicator(),
              if (c.uploading) ...[
                LinearProgressIndicator(value: c.progress),
                Row(
                  children: [
                    Text(
                      c.committing
                          ? msg('正在校验', 'Verifying')
                          : '${(c.progress! * 100).floor()}%',
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: c.committing ? null : c.pause,
                      child: Text(
                        c.paused ? msg('继续', 'Resume') : msg('暂停', 'Pause'),
                      ),
                    ),
                    TextButton(
                      onPressed: c.committing ? null : c.cancel,
                      child: Text(msg('取消', 'Cancel')),
                    ),
                  ],
                ),
              ] else
                FilledButton(
                  onPressed: !enabled || (custom && !stored && !hasPhoto)
                      ? null
                      : () => change(slot),
                  child: Text(msg('应用到此设备', 'Apply to this display')),
                ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(msg('时间靠右', 'Clock on right')),
                value: c.style.isOdd,
                onChanged: !enabled
                    ? null
                    : (_) => run(() => c.layout(c.style ^ 1)),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(msg('夜间模式', 'Night mode')),
                value: c.style & 2 != 0,
                onChanged: !enabled
                    ? null
                    : (_) => run(() => c.layout(c.style ^ 2)),
              ),
            ],
          ),
        ),
        if (c.mag != 0)
          section(
            msg('罗盘与车头方向', 'Compass'),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Transform.rotate(
                      angle: (heading ?? 0) * math.pi / 180,
                      child: Icon(
                        heading == null
                            ? Icons.explore_off_outlined
                            : Icons.navigation_rounded,
                        size: 36,
                        color: AppColors.cyan,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '${heading != null ? "$cardinal $heading°  " : ""}${magnetic[c.mag == 4 && heading == null ? 3 : c.mag]}',
                      ),
                    ),
                  ],
                ),
                if (c.mag == 2)
                  LinearProgressIndicator(value: c.calibration / 100),
                const SizedBox(height: 10),
                Text(
                  msg(
                    '停车后操作。远离磁铁，依次让设备各面朝上。安装后对照已知方向校正车头。',
                    'Park first. Rotate away from magnets, then set a known vehicle heading.',
                  ),
                  style: const TextStyle(color: AppColors.textLo),
                ),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: !enabled || c.mag == 0
                          ? null
                          : () => run(() => c.calibrate(c.mag == 2 ? 0 : 1)),
                      child: Text(
                        c.mag == 2
                            ? msg('取消校准', 'Cancel')
                            : msg('地磁校准', 'Calibrate'),
                      ),
                    ),
                    TextButton(
                      onPressed: !enabled || heading == null ? null : reference,
                      child: Text(msg('车头方向', 'Heading offset')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (st.weatherCapable || st.canShareAltitude)
          section(
            st.weatherCapable && st.canShareAltitude
                ? msg('天气与海拔', 'Weather & altitude')
                : st.weatherCapable ? msg('天气', 'Weather') : msg('海拔', 'Altitude'),
            WeatherPanel(st),
          ),
        if (st.instrument.supported) ...[
          const SizedBox(height: 16),
          DisplaySettings(state: st),
        ],
      ],
    );
  }
}

class _Rings extends CustomPainter {
  const _Rings();
  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()
      ..color = Colors.white24
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(
        Offset(s.width * (665 + 9 * i) / 854, s.height * (288 + 13 * i) / 480),
        s.width * (230 - 25 * i) / 854,
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_Rings oldDelegate) => false;
}

class _Crop extends StatefulWidget {
  final Uint8List bytes;
  final bool zh;
  const _Crop(this.bytes, this.zh);
  @override
  State<_Crop> createState() => _CropState();
}

class _CropState extends State<_Crop> {
  double x = .5, y = .5, z = 1;
  @override
  Widget build(BuildContext context) {
    final zh = widget.zh;
    final align = Alignment(2 * x - 1, 2 * y - 1);
    return Scaffold(
      appBar: AppBar(title: Text(zh ? '裁切壁纸' : 'Crop wallpaper')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            AspectRatio(
              aspectRatio: 854 / 480,
              child: ClipRect(
                child: Transform.scale(
                  scale: z,
                  alignment: align,
                  child: Image.memory(
                    widget.bytes,
                    fit: BoxFit.cover,
                    alignment: align,
                    gaplessPlayback: true,
                  ),
                ),
              ),
            ),
            for (var i = 0; i < 3; i++)
              Row(
                children: [
                  Text(
                    (zh ? ['水平', '垂直', '放大'] : ['Pan X', 'Pan Y', 'Zoom'])[i],
                  ),
                  Expanded(
                    child: Slider(
                      min: i == 2 ? 1 : 0,
                      max: i == 2 ? 3 : 1,
                      value: [x, y, z][i],
                      onChanged: (v) => setState(() {
                        if (i == 0) {
                          x = v;
                        } else if (i == 1) {
                          y = v;
                        } else {
                          z = v;
                        }
                      }),
                    ),
                  ),
                ],
              ),
            FilledButton(
              onPressed: () => Navigator.pop(context, (x, y, z)),
              child: Text(zh ? '使用此裁切' : 'Use crop'),
            ),
          ],
        ),
      ),
    );
  }
}
