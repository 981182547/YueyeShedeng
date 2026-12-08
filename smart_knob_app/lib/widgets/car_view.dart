import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle, AssetManifest;

import '../i18n/strings.dart';
import '../models/lamp.dart';
import '../state/app_state.dart';
import '../theme.dart';

class LampLit {
  final double spot;
  final double drl;
  final double ambient;

  const LampLit({required this.spot, required this.drl, required this.ambient});
  static const dark = LampLit(spot: 0, drl: 0, ambient: 0);

  double get solid => spot > drl ? spot : drl;
  bool get anySolid => solid > 0;
  bool get hasRing => ambient > 0;
  bool get any => anySolid || hasRing;
}

enum LampLabel { none, group }

class CarView extends StatefulWidget {
  final AppState state;
  final void Function(int groupId) onTapGroup;
  final int? highlightGroup;
  final LampLabel labelMode;

  const CarView({
    super.key,
    required this.state,
    required this.onTapGroup,
    this.highlightGroup,
    this.labelMode = LampLabel.none,
  });

  @override
  State<CarView> createState() => _CarViewState();
}

class _CarViewState extends State<CarView> with TickerProviderStateMixin {
  String? _asset;
  double _aspect = 16 / 9;
  bool _loading = true;

  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 550),
  );

  late final AnimationController _party = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: kPartyCycleMs),
  );

  double _flashLevel(double t, int speed) {
    final ms = t * 550;
    if (speed == 0) return ms < 240 ? 1 : 0; // 慢闪
    if (speed == 2) return ((ms ~/ 45) % 2 == 0) ? 1 : 0; // 高频快闪
    // 标准三连闪 + 间隔
    if (ms < 50) return 1;
    if (ms < 100) return 0;
    if (ms < 150) return 1;
    if (ms < 200) return 0;
    if (ms < 250) return 1;
    return 0;
  }

  @override
  void initState() {
    super.initState();
    _resolveImage();
  }

  @override
  void dispose() {
    _flash.dispose();
    _party.dispose();
    super.dispose();
  }

  Future<void> _resolveImage() async {
    String? path;
    try {
      await rootBundle.load(kCarImagePreferred);
      path = kCarImagePreferred;
    } catch (_) {
      try {
        final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
        final imgs = manifest
            .listAssets()
            .where((k) => k.startsWith(kCarImageDir))
            .where((k) {
              final l = k.toLowerCase();
              return l.endsWith('.png') ||
                  l.endsWith('.jpg') ||
                  l.endsWith('.jpeg') ||
                  l.endsWith('.webp');
            })
            .toList()
          ..sort();
        if (imgs.isNotEmpty) path = imgs.first;
      } catch (_) {}
    }

    if (path == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    final completer = Completer<ui.Image>();
    final stream = AssetImage(path).resolve(const ImageConfiguration());
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) completer.complete(info.image);
        stream.removeListener(listener);
      },
      onError: (e, _) {
        if (!completer.isCompleted) completer.completeError(e);
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);

    try {
      final img = await completer.future;
      if (!mounted) return;
      setState(() {
        _asset = path;
        _aspect = img.width / img.height;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _run(AnimationController c, bool on) {
    if (on && !c.isAnimating) {
      c.repeat();
    } else if (!on && c.isAnimating) {
      c.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return AspectRatio(
        aspectRatio: _aspect,
        child: const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_asset == null) return _MissingImageHint(s: widget.state.s);

    final st = widget.state;
    final partying = st.party;
    final flashing = st.flashMask != 0 && !partying;
    _run(_flash, flashing);
    _run(_party, partying);

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: AspectRatio(
        aspectRatio: _aspect,
        child: InteractiveViewer(
          maxScale: 4,
          child: LayoutBuilder(
            builder: (context, c) {
              final w = c.maxWidth;
              final h = c.maxHeight;

              return AnimatedBuilder(
                animation: Listenable.merge([_flash, _party]),
                builder: (context, _) {
                  final flashLevel = flashing
                      ? _flashLevel(_flash.value, st.sensor.strobeSpeed)
                      : 1.0;
                  final partyGroup = partying
                      ? partyGroupAt(
                          (_party.value * kPartyCycleMs).floor(), st.partyOrder)
                      : null;

                  LampLit litOf(int g) {
                    if (!st.isGroupPresent(g)) return LampLit.dark;
                    if (partying) {
                      return g == partyGroup
                          ? const LampLit(spot: 1, drl: 0, ambient: 0)
                          : LampLit.dark;
                    }
                    final spotLevel = st.isGroupFlashing(g) ? flashLevel : 1.0;
                    return LampLit(
                      spot: st.isGroupFnOn(g, LampFn.spot)
                          ? st.fnIntensity(g, LampFn.spot) * spotLevel
                          : 0,
                      drl: st.isGroupFnOn(g, LampFn.drl)
                          ? st.fnIntensity(g, LampFn.drl)
                          : 0,
                      ambient: st.isGroupFnOn(g, LampFn.ambient)
                          ? st.fnIntensity(g, LampFn.ambient)
                          : 0,
                    );
                  }

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.asset(_asset!, fit: BoxFit.contain),
                      for (final l in kLamps)
                        _LampDot(
                          lamp: l,
                          boxW: w,
                          boxH: h,
                          lit: litOf(l.group),
                          on: st.isGroupPresent(l.group) &&
                              (partying || st.isGroupLit(l.group)),
                          instant: partying || st.isGroupFlashing(l.group),
                          highlighted: widget.highlightGroup == l.group,
                          label: widget.labelMode == LampLabel.group
                              ? '${l.group + 1}'
                              : null,
                        ),
                      for (final l in kLamps)
                        if (st.isGroupPresent(l.group))
                          Positioned(
                            left: l.hx0 * w,
                            top: l.hy0 * h,
                            width: l.hitW * w,
                            height: l.hitH * h,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => widget.onTapGroup(l.group),
                            ),
                          ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _LampDot extends StatelessWidget {
  final Lamp lamp;
  final double boxW;
  final double boxH;
  final LampLit lit;
  final bool on;
  final bool instant;
  final bool highlighted;
  final String? label;

  const _LampDot({
    required this.lamp,
    required this.boxW,
    required this.boxH,
    required this.lit,
    required this.on,
    required this.instant,
    required this.highlighted,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final d = lamp.size * boxW;
    final isBar = lamp.shape == LampShape.bar;
    final w = d;
    final h = isBar ? d * kBarHeightRatio : d;

    return Positioned(
      left: lamp.x * boxW - w / 2,
      top: lamp.y * boxH - h / 2,
      width: w,
      height: h,
      child: IgnorePointer(
        child: Center(
          child: AnimatedContainer(
            duration: Duration(milliseconds: instant ? 0 : 200),
            width: w,
            height: h,
            decoration: _outerDeco(d, isBar, h),
            alignment: Alignment.center,
            child: lit.hasRing ? _ring(d, isBar, w, h) : _labelText(),
          ),
        ),
      ),
    );
  }

  BoxDecoration _outerDeco(double d, bool isBar, double h) {
    final v = lit.solid;
    return BoxDecoration(
      shape: isBar ? BoxShape.rectangle : BoxShape.circle,
      borderRadius: isBar ? BorderRadius.circular(h / 2) : null,
      color: lit.anySolid
          ? AppColors.lightWhite.withValues(alpha: 0.30 + 0.65 * v)
          : const Color(0xFF0B0D11).withValues(alpha: 0.9),
      border: Border.all(
        color: lit.anySolid
            ? AppColors.lightWhite
            : (highlighted
                ? AppColors.accent
                : Colors.white.withValues(alpha: on ? 0.55 : 0.22)),
        width: highlighted ? 2.0 : 1.2,
      ),
      boxShadow: lit.anySolid
          ? [
              BoxShadow(
                color: AppColors.lightWhite.withValues(alpha: 0.78 * v),
                blurRadius: d * (0.45 + 0.65 * v),
                spreadRadius: d * 0.30 * v,
              ),
              BoxShadow(
                color: AppColors.lightWhite.withValues(alpha: 0.38 * v),
                blurRadius: d * (0.9 + 1.7 * v),
                spreadRadius: d * 0.78 * v,
              ),
            ]
          : null,
    );
  }

  Widget _ring(double d, bool isBar, double w, double h) {
    final v = lit.ambient;
    final rw = w * 0.74;
    final rh = isBar ? h * 0.62 : h * 0.74;
    final stroke = (d * 0.10).clamp(1.6, 4.0);
    return Container(
      width: rw,
      height: rh,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: isBar ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: isBar ? BorderRadius.circular(rh / 2) : null,
        border: Border.all(
          color: AppColors.lightYellow
              .withValues(alpha: (0.45 + 0.55 * v).clamp(0.0, 1.0)),
          width: stroke,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.lightYellow.withValues(alpha: 0.55 * v),
            blurRadius: d * (0.30 + 0.45 * v),
            spreadRadius: d * 0.10 * v,
          ),
        ],
      ),
      child: _labelText(),
    );
  }

  Widget? _labelText() => label == null
      ? null
      : Text(
          label!,
          style: TextStyle(
            fontSize: (lamp.size * boxW * 0.5).clamp(8.0, 13.0),
            height: 1,
            fontWeight: FontWeight.w700,
            color: lit.anySolid ? Colors.black87 : Colors.white70,
          ),
        );
}

class _MissingImageHint extends StatelessWidget {
  final S s;
  const _MissingImageHint({required this.s});

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
        ),
        child: Center(
          child: Text(
            '${s.noCarImage}\n${s.noCarImageHint}',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textLo, fontSize: 12.5),
          ),
        ),
      ),
    );
  }
}
