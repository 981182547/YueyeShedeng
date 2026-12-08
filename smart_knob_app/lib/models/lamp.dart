import 'package:flutter/material.dart';

import '../i18n/strings.dart';
import '../theme.dart';

enum LampShape { round, bar }

/// 8 组 × 3 路（每组占 4 位，第 4 位空）通道映射，与 2.0 固件完全一致。
const int kGroupCount = 8;
const int kChPerGroup = 4;
const int kChTotal = kGroupCount * kChPerGroup;

class LampFn {
  static const spot = 0; // 白光
  static const drl = 1; // 日行灯
  static const ambient = 2; // 氛围灯（外圈黄光）
  static const all = [spot, drl, ambient];
}

int chOf(int group, int fn) => group * kChPerGroup + fn;
int groupBits(int group) => 0x7 << (group * kChPerGroup);

const int kChMaskAll = 0x77777777;
const int kGroupsAll = 0xFF;
const int kBootMask = 0;

class Section {
  final int id;
  final int groups;
  final int board;
  final bool hasDim;

  const Section(this.id, this.groups, this.board, {this.hasDim = false});

  bool contains(int g) => ((groups >> g) & 1) == 1;
  List<int> get groupIds =>
      [for (var g = 0; g < kGroupCount; g++) if (contains(g)) g];
}

const kSectionMain = Section(0, 0x0F, 0, hasDim: true);
const kSectionAux = Section(1, 0xF0, 1);
const kSections = [kSectionMain, kSectionAux];

Section sectionOf(int group) => group < 4 ? kSectionMain : kSectionAux;
int boardOf(int group) => group ~/ 4;
const int kAllBoards = 0x03;

class Lamp {
  final int id;
  final int group;
  final double x;
  final double y;
  final double size;
  final LampShape shape;
  final double hx0, hy0, hx1, hy1;

  const Lamp({
    required this.id,
    required this.group,
    required this.x,
    required this.y,
    required this.size,
    required this.hx0,
    required this.hy0,
    required this.hx1,
    required this.hy1,
    this.shape = LampShape.round,
  });

  double get hitW => hx1 - hx0;
  double get hitH => hy1 - hy0;
}

const double kBarHeightRatio = 0.24;

class LampGroup {
  final int id;
  const LampGroup({required this.id});

  int get spotCh => chOf(id, LampFn.spot);
  int get drlCh => chOf(id, LampFn.drl);
  int get ambientCh => chOf(id, LampFn.ambient);
}

const String kCarImagePreferred = 'assets/images/newcar.png';
const String kCarImageDir = 'assets/images/';

const List<Lamp> kLamps = [
  // 1 前杠灯
  Lamp(id: 0, group: 0, x: 0.590, y: 0.556, size: 0.041, hx0: 0.550, hy0: 0.500, hx1: 0.630, hy1: 0.615),
  Lamp(id: 1, group: 0, x: 0.901, y: 0.549, size: 0.041, hx0: 0.860, hy0: 0.490, hx1: 0.945, hy1: 0.610),
  // 2 A柱直射
  Lamp(id: 2, group: 1, x: 0.450, y: 0.328, size: 0.030, hx0: 0.433, hy0: 0.280, hx1: 0.478, hy1: 0.385),
  Lamp(id: 3, group: 1, x: 0.777, y: 0.329, size: 0.036, hx0: 0.748, hy0: 0.280, hx1: 0.796, hy1: 0.385),
  // 3 A柱侧位
  Lamp(id: 4, group: 2, x: 0.414, y: 0.328, size: 0.036, hx0: 0.385, hy0: 0.280, hx1: 0.433, hy1: 0.385),
  Lamp(id: 5, group: 2, x: 0.811, y: 0.329, size: 0.028, hx0: 0.796, hy0: 0.280, hx1: 0.840, hy1: 0.385),
  // 4 顶灯
  Lamp(id: 6, group: 3, x: 0.550, y: 0.121, size: 0.032, hx0: 0.522, hy0: 0.070, hx1: 0.5705, hy1: 0.175),
  Lamp(id: 7, group: 3, x: 0.591, y: 0.124, size: 0.032, hx0: 0.5705, hy0: 0.070, hx1: 0.620, hy1: 0.175),
  // 5 前杠内侧
  Lamp(id: 8, group: 4, x: 0.694, y: 0.505, size: 0.054, shape: LampShape.bar, hx0: 0.660, hy0: 0.475, hx1: 0.738, hy1: 0.547),
  Lamp(id: 9, group: 4, x: 0.784, y: 0.504, size: 0.050, shape: LampShape.bar, hx0: 0.748, hy0: 0.475, hx1: 0.825, hy1: 0.547),
  // 6 前杠外侧
  Lamp(id: 10, group: 5, x: 0.723, y: 0.589, size: 0.059, shape: LampShape.bar, hx0: 0.685, hy0: 0.547, hx1: 0.7565, hy1: 0.625),
  Lamp(id: 11, group: 5, x: 0.790, y: 0.587, size: 0.051, shape: LampShape.bar, hx0: 0.7565, hy0: 0.547, hx1: 0.830, hy1: 0.625),
  // 7 右侧灯 / 8 左侧灯
  Lamp(id: 12, group: 6, x: 0.413, y: 0.111, size: 0.034, hx0: 0.385, hy0: 0.060, hx1: 0.445, hy1: 0.170),
  Lamp(id: 13, group: 7, x: 0.708, y: 0.131, size: 0.033, hx0: 0.678, hy0: 0.080, hx1: 0.740, hy1: 0.185),
];

const List<LampGroup> kGroups = [
  LampGroup(id: 0),
  LampGroup(id: 1),
  LampGroup(id: 2),
  LampGroup(id: 3),
  LampGroup(id: 4),
  LampGroup(id: 5),
  LampGroup(id: 6),
  LampGroup(id: 7),
];

LampGroup groupById(int id) => kGroups[id];
String groupName(S s, int id) => s.groupName(id);
String groupSubtitle(S s, int id) => s.groupSubtitle(id);
String sectionName(S s, Section sec) =>
    sec.id == kSectionMain.id ? s.sectionMain : s.sectionAux;

String fnName(S s, int fn) => switch (fn) {
      LampFn.spot => s.fnSpot,
      LampFn.drl => s.fnDrl,
      LampFn.ambient => s.fnAmbient,
      _ => '',
    };

class GroupAct {
  static const off = 0;
  static const white = 1;
  static const drl = 2;
  static const ambient = 3;
  static const flash = 4;
  static const dim = 5;
}

int? groupActOf(int chMask, int flashMask, int dimMask, int g) {
  final bits = (chMask >> (g * kChPerGroup)) & 0x7;
  final flash = ((flashMask >> g) & 1) == 1;
  final dim = ((dimMask >> g) & 1) == 1;
  const spot = 1 << LampFn.spot;
  const drl = 1 << LampFn.drl;
  const amb = 1 << LampFn.ambient;

  if (bits == 0) return GroupAct.off;
  if (bits == spot && flash) return GroupAct.flash;
  if (bits == (spot | drl) && dim) return GroupAct.dim;
  if (flash || dim) return null;
  if (bits == spot) return GroupAct.white;
  if (bits == drl) return GroupAct.drl;
  if (bits == amb) return GroupAct.ambient;
  return null;
}

class ActInfo {
  final int act;
  final IconData icon;
  final Color color;
  const ActInfo(this.act, this.icon, this.color);
}

const kActWhite = ActInfo(GroupAct.white, Icons.lightbulb_circle, Color(0xFF7FB2FF));
const kActDrl = ActInfo(GroupAct.drl, Icons.wb_twilight, Color(0xFFBFD4E6));
const kActAmbient = ActInfo(GroupAct.ambient, Icons.blur_circular, Color(0xFFFFB84D));
const kActFlash = ActInfo(GroupAct.flash, Icons.flash_on, Color(0xFFFF4D4D));
const kActDim = ActInfo(GroupAct.dim, Icons.brightness_low, Color(0xFF9FB6D9));
const kActOff = ActInfo(GroupAct.off, Icons.power_settings_new, AppColors.textHi);

List<ActInfo?> actSlots(Section sec) => [
      kActWhite,
      kActDrl,
      kActAmbient,
      kActFlash,
      sec.hasDim ? kActDim : null,
      kActOff,
    ];

String actName(S s, int? act) => switch (act) {
      GroupAct.off => s.actOff,
      GroupAct.white => s.actWhite,
      GroupAct.drl => s.actDrl,
      GroupAct.ambient => s.actAmbient,
      GroupAct.flash => s.actFlash,
      GroupAct.dim => s.actDim,
      _ => s.customized,
    };

const List<int> kPartyOrder = [0, 1, 2, 3, 4, 5, 6, 7];
const int kPartyStepMs = 60;
const int kPartyStepsPerGroup = 4;
const int kPartyCycleMs = kGroupCount * kPartyStepsPerGroup * kPartyStepMs;

int? partyGroupAt(int ms, List<int> order) {
  if (order.isEmpty) return null;
  final step = (ms ~/ kPartyStepMs) % (order.length * kPartyStepsPerGroup);
  if ((step % kPartyStepsPerGroup).isOdd) return null;
  return order[step ~/ kPartyStepsPerGroup];
}

class FixedDuty {
  static const drl = 100;
  static const ambient = 100;
  static const dim = 10;
}

double fnDisplayScale(int fn) => switch (fn) {
      LampFn.spot => 1.00,
      LampFn.drl => 0.45,
      LampFn.ambient => 0.55,
      _ => 0.0,
    };

Color fnColor(int fn) =>
    fn == LampFn.ambient ? AppColors.lightYellow : AppColors.lightWhite;
