#include "ui.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>

LV_FONT_DECLARE(sp_cn_20);
LV_FONT_DECLARE(sp_cn_26);
LV_FONT_DECLARE(sp_digits);

namespace spotlight {
namespace {
constexpr uint32_t bg = 0x080E16, panel = 0x142130, line = 0x283A4C;
constexpr uint32_t white = 0xEDF4FA, muted = 0x91A6BA, green = 0x55DFB1;
constexpr uint32_t exit_accent = 0xFF8085;
constexpr uint32_t accents[] = {0x62CCF5, 0xFF6573, 0xFFB05A,
                                0x68B8FF, 0x75DDBD, 0xBCACF7};
const char *names[] = {"越野姿态仪", "赛道极速", "经典黑橙",
                       "美漫蛛网",   "纯色极简", "营地星轨"};
const char *groups[] = {"前杠灯",   "A柱直射",  "A柱侧位", "顶灯",
                        "前杠内侧", "前杠外侧", "右侧灯",  "左侧灯"};
int Dial(int d) { return (d % 6 + 6) % 6; }
lv_obj_t *Box(lv_obj_t *parent, int x, int y, int w, int h, uint32_t color,
              int radius = 18) {
  auto *o = lv_obj_create(parent);
  lv_obj_remove_style_all(o);
  lv_obj_set_pos(o, x, y);
  lv_obj_set_size(o, w, h);
  lv_obj_set_style_bg_color(o, lv_color_hex(color), 0);
  lv_obj_set_style_bg_opa(o, LV_OPA_COVER, 0);
  lv_obj_set_style_radius(o, radius, 0);
  lv_obj_remove_flag(o, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_remove_flag(o, LV_OBJ_FLAG_CLICKABLE);
  return o;
}
lv_obj_t *Text(lv_obj_t *parent, int x, int y, int w, const char *s,
               uint32_t color = white, const lv_font_t *font = &sp_cn_20) {
  auto *o = lv_label_create(parent);
  lv_obj_set_pos(o, x, y);
  lv_obj_set_width(o, w);
  lv_obj_set_style_text_font(o, font, 0);
  lv_obj_set_style_text_color(o, lv_color_hex(color), 0);
  lv_obj_set_style_text_align(o, LV_TEXT_ALIGN_CENTER, 0);
  lv_obj_remove_flag(o, LV_OBJ_FLAG_CLICKABLE);
  lv_label_set_text(o, s);
  return o;
}
void Label(lv_obj_t *o, const char *s) {
  if (o && std::strcmp(lv_label_get_text(o), s) != 0)
    lv_label_set_text(o, s);
}
void Callback(lv_obj_t *o, lv_event_code_t code, std::function<void()> fn) {
  auto *call = new std::function<void()>(std::move(fn));
  lv_obj_add_event_cb(
      o,
      [](lv_event_t *e) {
        (*static_cast<std::function<void()> *>(lv_event_get_user_data(e)))();
      },
      code, call);
  lv_obj_add_event_cb(
      o,
      [](lv_event_t *e) {
        delete static_cast<std::function<void()> *>(lv_event_get_user_data(e));
      },
      LV_EVENT_DELETE, call);
}
lv_obj_t *Ring(lv_obj_t *root, int x, int y, int size, uint32_t color,
               int width, int start, int end) {
  auto *o = lv_arc_create(root);
  lv_obj_remove_style_all(o);
  lv_obj_set_pos(o, x, y);
  lv_obj_set_size(o, size, size);
  lv_arc_set_rotation(o, 0);
  lv_arc_set_bg_angles(o, start, end);
  lv_obj_set_style_arc_color(o, lv_color_hex(color), LV_PART_MAIN);
  lv_obj_set_style_arc_width(o, width, LV_PART_MAIN);
  lv_obj_set_style_arc_rounded(o, ((end - start) != 1), LV_PART_MAIN);
  lv_obj_remove_flag(o, LV_OBJ_FLAG_CLICKABLE);
  return o;
}
void Battery(char *out, size_t size, int battery) {
  if (battery < 0)
    std::snprintf(out, size, "--");
  else
    std::snprintf(out, size, "%d%%", std::clamp(battery, 0, 100));
}
} // namespace
void ProductUi::Init(std::function<void(UiAction, int)> action) {
  action_ = std::move(action);
  Build();
}
void ProductUi::Send(UiAction action, int value) {
  if (action_)
    action_(action, value);
}
void ProductUi::Open(UiPage page) {
  if (page == page_)
    return;
  if (page_ == UiPage::Voice) Send(UiAction::CancelVoice);
  page_ = page;
  if (page_ == UiPage::Voice) Send(UiAction::VoiceStart);
  repaint_ = true;
}
lv_obj_t *ProductUi::Button(lv_obj_t *parent, int x, int y, int w, int h,
                            const char *text, uint32_t fill,
                            std::function<void()> tap, bool compact) {
  auto *o = Box(parent, x, y, w, h, fill, h / 2);
  lv_obj_add_flag(o, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_set_ext_click_area(o, 3);
  lv_obj_remove_flag(o, LV_OBJ_FLAG_PRESS_LOCK);
  lv_obj_set_style_bg_color(o, lv_color_hex(0x344A60), LV_STATE_PRESSED);
  lv_obj_set_style_border_color(o, lv_color_hex(line), 0);
  lv_obj_set_style_border_width(o, 1, 0);
  auto *label = Text(o, 0, 0, w - 4, text, white, compact ? &sp_cn_20 : &sp_cn_26);
  lv_obj_center(label);
  Callback(o, LV_EVENT_CLICKED, std::move(tap));
  return o;
}
void ProductUi::Return(UiPage page, const char *label) {
  Button(root_, 133, 362, 214, 76, label, panel, [this, page] { Open(page); });
}
void ProductUi::Build() {
  auto *old = root_;
  root_ = lv_obj_create(nullptr);
  lv_obj_remove_style_all(root_);
  lv_obj_set_size(root_, 480, 480);
  lv_obj_set_style_bg_color(root_, lv_color_hex(bg), 0);
  lv_obj_set_style_bg_opa(root_, LV_OPA_COVER, 0);
  lv_obj_set_style_text_font(root_, &sp_cn_20, 0);
  lv_obj_remove_flag(root_, LV_OBJ_FLAG_SCROLLABLE);
  status_ = main_value_ = secondary_ = voice_status_ = transcript_ = reply_ =
      mic_label_ = mic_button_ = meter_ = nullptr;
  horizon_line_ = nullptr;
  horizon_valid_ = false;
  modes_label_ = level_hint_ = level_reading_ = settings_title_ = nullptr;

  conversation_ = conversation_transcript_ = conversation_reply_ =
      conversation_heading_ = nullptr;
  party_label_ = nullptr;
  for (auto &o : channel_buttons_) o = nullptr;
  for (auto &o : group_buttons_)
    o = nullptr;
  for (auto &o : group_labels_)
    o = nullptr;
  for (auto &o : mode_buttons_)
    o = nullptr;
  for (auto &o : track_segments_)
    o = nullptr;
  for (auto &o : slider_values_)
    o = nullptr;
  for (auto &o : slider_objects_)
    o = nullptr;
  if (page_ == UiPage::Home)
    BuildHome();
  else if (page_ == UiPage::Voice)
    BuildVoice();
  else if (page_ == UiPage::Lights)
    BuildLights();
  else if (page_ == UiPage::Settings)
    BuildSettings();
  else if (page_ == UiPage::Modes)
    BuildModes();
  else if (page_ == UiPage::Channels)
    BuildChannels();
  else if (page_ == UiPage::Batch)
    BuildBatch();
  else if (page_ == UiPage::Level)
    BuildLevel();
  else
    BuildPairing();
  lv_screen_load(root_);
  if (old)
    lv_obj_delete(old);
  repaint_ = false;
  Paint();
  built_dial_ = Dial(state_.dial);
  built_page_ = page_;
  ++render_generation_;
}
void ProductUi::BuildHome() {
  const int d = Dial(state_.dial);
  const auto accent = accents[d];
  // Keep the entire central band free of controls for deliberate dial swipes.
  if (d == 0) {
    Ring(root_, 11, 11, 458, 0x294458, 2, 149, 31);
    for (int i = 0; i <= 30; ++i) {
      const int a = 165 + 7 * i;
      Ring(root_, 20, 20, 440,
           i == 15 ? accent
           : i % 3 ? 0x355264
                   : 0x6398AC,
           i == 15 ? 19
           : i % 3 ? 6
                   : 12,
           a, a + 1);
    }
  } else if (d == 1) {
    for (int i = 0; i < 23; ++i)
      track_segments_[i] =
          Ring(root_, 15, 15, 450, accent, 14, 145 + i * 11, 151 + i * 11);
    Ring(root_, 40, 40, 400, 0x5A2A36, 2, 165, 15);
  } else if (d == 2) {
    Ring(root_, 16, 16, 448, 0x663812, 3, 149, 31);
    for (int i = 0; i < 41; ++i) {
      const int a = 150 + i * 6;
      Ring(root_, 26, 26, 428, i % 5 ? 0x855027 : accent, i % 5 ? 5 : 16, a,
           a + 1);
    }
  } else if (d == 3) {
    for (int i = 0; i < 6; ++i) {
      Ring(root_, 14 + i * 9, 14 + i * 9, 452 - 18 * i,
           i % 2 ? 0x264873 : 0x513045, 2, 145, 35);
    }
    for (int i = 0; i <= 12; ++i) {
      const int a = 150 + i * 20;
      Ring(root_, 14, 14, 452, i % 2 ? 0xAB4458 : 0x358AD1, 48, a, a + 1);
    }
  } else if (d == 4) {
    Ring(root_, 18, 18, 444, 0x1A4B43, 3, 158, 22);
    Ring(root_, 18, 18, 444, accent, 4, 251, 289);
  } else {
    for (int i = 0; i < 78; ++i) {
      const double a = (148 + (i * 137) % 244) * 3.14159265 / 180.,
                   r = 172 + (i * 37) % 57;
      Box(root_, int(239 + r * std::cos(a)), int(239 + r * std::sin(a)),
          i % 4 ? 2 : 4, i % 4 ? 2 : 4, i % 3 ? 0x667AA7 : 0xCBBCFF, 2);
    }
    Ring(root_, 18, 18, 444, 0x604994, 5, 170, 290);
    Ring(root_, 30, 30, 420, 0x306457, 3, 248, 8);
    Box(root_, 327, 42, 12, 12, accent, 6);
  }
  Text(root_, 100, 68, 280, names[d], accent, &sp_cn_26);
  status_ = Text(root_, 69, 95, 342, "", muted);
  main_value_ = Text(root_, 40, 145, 400, "", white, &sp_digits);
  if (d == 0) {
    for (int x : {82, 361})
      Box(root_, x, 231, 37, 3, muted, 1);
    horizon_line_ = lv_line_create(root_);
    lv_obj_set_pos(horizon_line_, 124, 206);
    lv_obj_set_style_line_color(horizon_line_, lv_color_hex(accent), 0);
    lv_obj_set_style_line_width(horizon_line_, 4, 0);
    Box(root_, 235, 227, 10, 10, white, 5);
  } else {
    Text(root_, 110, 218, 260, d >= 4 ? "设备电量" : "白光亮度", accent);
  }
  secondary_ = Text(root_, 60, 257, 360, "", muted);
  Button(root_, 59, 303, 114, 80, "灯光", panel,
         [this] { Open(UiPage::Lights); });
  auto *voice = Button(root_, 182, 303, 116, 80, "语音", accent,
                       [this] { Open(UiPage::Voice); });
  lv_obj_set_style_text_color(lv_obj_get_child(voice, 0), lv_color_hex(bg), 0);
  lv_obj_set_style_bg_color(voice, lv_color_hex(white), LV_STATE_PRESSED);
  Button(root_, 307, 303, 114, 80, "设置", panel,
         [this] { Open(UiPage::Settings); });
  for (int i = 0; i < 6; ++i)
    Box(root_, 180 + 21 * i, 414, i == d ? 16 : 9, 8, i == d ? accent : line,
        4);
  Callback(root_, LV_EVENT_PRESSED, [this] {
    auto *indev = lv_indev_active();
    if (!indev)
      return;
    lv_point_t point;
    lv_indev_get_point(indev, &point);
    swipe_x_ = point.x;
    swipe_y_ = point.y;
    swipe_active_ = true;
  });
  Callback(root_, LV_EVENT_PRESS_LOST, [this] { swipe_active_ = false; });
  Callback(root_, LV_EVENT_RELEASED, [this] {
    auto *indev = lv_indev_active();
    if (!indev || !swipe_active_)
      return;
    swipe_active_ = false;
    lv_point_t point;
    lv_indev_get_point(indev, &point);
    const int dx = point.x - swipe_x_, dy = point.y - swipe_y_;
    if (std::abs(dx) >= 50 && std::abs(dx) > std::abs(dy))
      Send(UiAction::Dial, (Dial(state_.dial) + (dx < 0 ? 1 : 5)) % 6);
  });
}
void ProductUi::BuildVoice() {
  voice_status_text_.clear();
  Text(root_, 120, 44, 240, "语音助手", white, &sp_cn_26);
  voice_status_ = Text(root_, 65, 86, 350, "", accents[Dial(state_.dial)]);
  lv_obj_set_height(voice_status_, 32);
  lv_label_set_long_mode(voice_status_, LV_LABEL_LONG_DOT);
  auto *card = Box(root_, 57, 125, 366, 113, panel, 24);
  lv_obj_add_flag(card, LV_OBJ_FLAG_CLICKABLE);
  Callback(card, LV_EVENT_CLICKED, [this] { ShowConversation(); });
  transcript_ = Text(card, 17, 10, 332, "请直接说话", white);
  lv_obj_set_height(transcript_, 32);
  lv_label_set_long_mode(transcript_, LV_LABEL_LONG_DOT);
  reply_ = Text(card, 17, 44, 332, "", muted);
  lv_obj_set_height(reply_, 32);
  lv_label_set_long_mode(reply_, LV_LABEL_LONG_DOT);
  Text(card, 17, 77, 332, "说“拜拜”退出 · 点击查看对话", muted);
  meter_ = lv_bar_create(root_);
  lv_obj_set_pos(meter_, 158, 244);
  lv_obj_set_size(meter_, 164, 6);
  lv_bar_set_range(meter_, 0, 100);
  lv_obj_remove_flag(meter_, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_set_style_bg_color(meter_, lv_color_hex(green), LV_PART_INDICATOR);
  // Keep the large touch target but avoid a large dim red field on the AMOLED.
  mic_button_ = Box(root_, 66, 257, 348, 94, 0x1D6554, 47);
  lv_obj_set_style_bg_color(mic_button_, lv_color_hex(bg), LV_STATE_USER_1);
  lv_obj_set_style_border_width(mic_button_, 2, 0);
  lv_obj_set_style_border_color(mic_button_, lv_color_hex(green), 0);
  lv_obj_set_style_border_color(mic_button_, lv_color_hex(exit_accent), LV_STATE_USER_1);
  Return(UiPage::Home, "返回表盘");
  lv_obj_add_flag(mic_button_, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_remove_flag(mic_button_, LV_OBJ_FLAG_PRESS_LOCK);
  lv_obj_remove_flag(mic_button_, LV_OBJ_FLAG_SCROLL_ON_FOCUS);
  lv_obj_set_ext_click_area(mic_button_, 2);
  mic_label_ = Text(mic_button_, 0, 0, 338, "开始对话", white);
  lv_obj_center(mic_label_);
  Callback(mic_button_, LV_EVENT_CLICKED, [this] {
    if (state_.dialog)
      Open(UiPage::Home);
    else
      Send(UiAction::VoiceStart);
  });
}
void ProductUi::ShowConversation() {
  if (conversation_)
    return;
  conversation_ = Box(root_, 0, 0, 480, 480, bg, 0);
  lv_obj_add_flag(conversation_, LV_OBJ_FLAG_CLICKABLE);
  Text(conversation_, 100, 66, 280, "完整对话", white, &sp_cn_26);
  auto *scroll = Box(conversation_, 65, 124, 350, 232, panel, 22);
  lv_obj_add_flag(scroll, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_add_flag(scroll, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_set_scroll_dir(scroll, LV_DIR_VER);
  lv_obj_set_scrollbar_mode(scroll, LV_SCROLLBAR_MODE_ACTIVE);
  Text(scroll, 15, 12, 320, "你说", green);
  conversation_transcript_ = Text(scroll, 18, 47, 314, "", white);
  lv_obj_set_style_text_align(conversation_transcript_, LV_TEXT_ALIGN_LEFT, 0);
  conversation_heading_ = Text(scroll, 15, 90, 320, "助手回复", green);
  conversation_reply_ = Text(scroll, 18, 125, 314, "", white);
  lv_obj_set_style_text_align(conversation_reply_, LV_TEXT_ALIGN_LEFT, 0);
  auto *exit = Button(conversation_, 102, 366, 134, 64, "退出对话", bg,
                      [this] { Open(UiPage::Home); }, true);
  lv_obj_set_style_border_color(exit, lv_color_hex(exit_accent), 0);
  lv_obj_set_style_border_width(exit, 2, 0);
  Button(conversation_, 244, 366, 134, 64, "返回语音", panel, [this] {
    auto *old = conversation_;
    conversation_ = conversation_transcript_ = conversation_reply_ =
        conversation_heading_ = nullptr;
    lv_obj_delete(old);
  }, true);
  PaintConversation();
}
void ProductUi::PaintConversation() {
  if (!conversation_)
    return;
  Label(conversation_transcript_, state_.transcript.empty()
                                      ? "等待你的语音指令"
                                      : state_.transcript.c_str());
  Label(conversation_reply_, !state_.error.empty() ? state_.error.c_str()
                             : state_.reply.empty()
                                 ? state_.processing.empty()
                                       ? "等待助手回复"
                                       : state_.processing.c_str()
                                 : state_.reply.c_str());
  lv_obj_update_layout(conversation_transcript_);
  lv_obj_align_to(conversation_heading_, conversation_transcript_,
                  LV_ALIGN_OUT_BOTTOM_MID, 0, 18);
  lv_obj_align_to(conversation_reply_, conversation_heading_,
                  LV_ALIGN_OUT_BOTTOM_MID, 0, 9);
}
void ProductUi::BuildLights() {
  Text(root_, 113, 26, 254, "长按灯组可分路控制", muted);
  for (int tab = 0; tab < 2; ++tab) {
    auto *b =
        Button(root_, 99 + tab * 146, 60, 136, 72, tab ? "辅助灯" : "主灯",
               tab == int(auxiliary_) ? 0x245877 : panel, [this, tab] {
                 if (int(auxiliary_) != tab) {
                   auxiliary_ = tab;
                   repaint_ = true;
                 }
               });
    if (tab == int(auxiliary_))
      lv_obj_set_style_border_color(b, lv_color_hex(accents[Dial(state_.dial)]),
                                    0);
  }
  for (int n = 0; n < 4; ++n) {
    const int i = n + (auxiliary_ ? 4 : 0);
    auto *b =
        Button(root_, 51 + (n % 2) * 194, 145 + (n / 2) * 99, 184, 89,
               groups[i], panel, [] {});
    Callback(b, LV_EVENT_SHORT_CLICKED, [this, i] { Send(UiAction::GroupToggle, i); });
    Callback(b, LV_EVENT_LONG_PRESSED, [this, i] {
      selected_group_ = i;
      Open(UiPage::Channels);
    });
    group_buttons_[i] = b;
    lv_obj_set_style_radius(b, 25, 0);
    auto *label = lv_obj_get_child(b, 0);
    lv_obj_align(label, LV_ALIGN_TOP_MID, 0, 10);
    group_labels_[i] = Text(b, 1, 49, 180, "", muted);
  }
  auto *mode = Button(root_, 76, 349, 168, 72, "模式", 0x21415C,
                      [this] { Open(UiPage::Modes); });
  modes_label_ = lv_obj_get_child(mode, 0);
  Button(root_, 254, 349, 145, 72, "表盘", panel,
         [this] { Open(UiPage::Home); });
}
void ProductUi::BuildModes() {
  Text(root_, 84, 53, 312, "灯光模式", white, &sp_cn_26);
  Text(root_, 70, 91, 340, "应用到已亮灯组和下次开灯", muted);
  const char *modes[] = {"白光", "黄光", "日行", "爆闪"};
  for (int i = 0; i < 4; ++i)
    mode_buttons_[i] = Button(root_, 53 + (i % 2) * 192, 128 + (i / 2) * 81,
                              182, 72, modes[i], panel, [this, i] {
                                const int a[] = {1, 3, 2, 4};
                                Send(UiAction::Mode, a[i]);
                              });
  Slider(306, "白光", state_.brightness, UiAction::Brightness);
  Button(root_, 91, 361, 144, 72, "更多控制", panel,
         [this] { Open(UiPage::Batch); }, true);
  Button(root_, 245, 361, 144, 72, "返回灯光", panel,
         [this] { Open(UiPage::Lights); }, true);
}
void ProductUi::BuildChannels() {
  Text(root_, 103, 48, 274, groups[selected_group_], white, &sp_cn_26);
  Text(root_, 76, 85, 328, "分路开关 · 可组合点亮", muted);
  const char *labels[] = {"白光", "日行", "黄光"};
  for (int i = 0; i < 3; ++i)
    channel_buttons_[i] = Button(root_, 90, 123 + 77 * i, 300, 68, labels[i], panel,
        [this, i] { Send(UiAction::Channel, selected_group_ * 4 + i); }, true);
  Return(UiPage::Lights, "返回灯光");
}
void ProductUi::BuildBatch() {
  Text(root_, 105, 44, 270, "灯组快捷操作", white);
  const char *labels[] = {"主灯开", "主灯关", "辅助灯开", "辅助灯关", "主灯微亮", "全车关闭"};
  const int masks[] = {15, 15, 240, 240, 15, 255};
  for (int i = 0; i < 6; ++i) {
    const int mask = masks[i];
    Button(root_, 64 + (i % 2) * 181, 89 + (i / 2) * 74, 171, 65,
        labels[i], panel, [this, i, mask] {
          Send(UiAction::Batch, (mask << 8) | (i % 2 ? 0 : i == 4 ? 5 : state_.color));
        }, true);
  }
  auto *party = Button(root_, 87, 314, 306, 62, "", 0x21415C,
      [this] { Send(UiAction::Party); }, true);
  party_label_ = lv_obj_get_child(party, 0);
  Button(root_, 142, 386, 196, 60, "返回灯光", panel,
      [this] { Open(UiPage::Lights); }, true);
}
lv_obj_t *ProductUi::Slider(int y, const char *text, int value,
                            UiAction action) {
  const int slot = action == UiAction::Brightness ? 0
                   : action == UiAction::Volume   ? 1
                                                  : 2;
  Text(root_, 34, y - 5, 80, text, muted);
  slider_values_[slot] = Text(root_, 364, y - 5, 78, "", white);
  auto *slider = lv_slider_create(root_);
  slider_objects_[slot] = slider;
  lv_obj_remove_flag(slider, LV_OBJ_FLAG_ADV_HITTEST);
  lv_obj_add_flag(slider, LV_OBJ_FLAG_PRESS_LOCK);
  lv_obj_set_pos(slider, 124, y);
  lv_obj_set_size(slider, 230, 20);
  lv_slider_set_range(slider, action == UiAction::Backlight ? 5 : 0, 100);
  lv_slider_set_value(slider, value, LV_ANIM_OFF);
  lv_obj_set_style_bg_color(slider, lv_color_hex(line), LV_PART_MAIN);
  lv_obj_set_style_bg_color(slider, lv_color_hex(accents[Dial(state_.dial)]),
                            LV_PART_INDICATOR);
  lv_obj_set_style_bg_color(slider, lv_color_hex(white), LV_PART_KNOB);
  lv_obj_set_style_pad_all(slider, 11, LV_PART_KNOB);
  lv_obj_set_ext_click_area(slider, 24);
  Callback(slider, LV_EVENT_VALUE_CHANGED, [this, slider, action, slot] {
    const int value = lv_slider_get_value(slider);
    char text[16];
    std::snprintf(text, sizeof(text), "%d%%", value);
    Label(slider_values_[slot], text);
    Send(action, value);
  });
  return slider;
}
void ProductUi::BuildSettings() {
  settings_title_ = Text(root_, 100, 39, 280, "设备设置", white, &sp_cn_26);
  Slider(108, "音量", state_.volume, UiAction::Volume);
  Slider(188, "屏幕", state_.backlight, UiAction::Backlight);
  Button(root_, 44, 244, 191, 85, "允许新手机", panel,
         [this] { Open(UiPage::Pairing); });
  Button(root_, 245, 244, 191, 85, "水平归零", 0x21415C,
         [this] { Open(UiPage::Level); });
  Button(root_, 88, 344, 146, 76, "换表盘", panel, [this] {
    Send(UiAction::Dial, (Dial(state_.dial) + 1) % 6);
    Open(UiPage::Home);
  });
  Button(root_, 246, 344, 146, 76, "返回", panel,
         [this] { Open(UiPage::Home); });
}
void ProductUi::BuildLevel() {
  Text(root_, 100, 48, 280, "水平归零", white, &sp_cn_26);
  Text(root_, 60, 94, 360, "车辆停在平地后保持设备静止", muted);
  level_reading_ = Text(root_, 50, 136, 380, "", white);
  level_hint_ = Text(root_, 42, 179, 396, "", green, &sp_cn_26);
  Button(root_, 74, 250, 332, 89, "设为水平", 0x205777, [this] {
    if (state_.level_status != LevelStatus::Sampling)
      Send(UiAction::Calibrate);
  });
  Return(UiPage::Settings, "返回设置");
}
void ProductUi::BuildPairing() {
  Text(root_, 130, 61, 220, "手机绑定", muted);
  Text(root_, 100, 101, 280, "确认更换手机", white, &sp_cn_26);
  auto *card = Box(root_, 73, 158, 334, 144, panel, 24);
  Text(card, 17, 19, 300,
       "允许附近的新手机绑定\n新手机绑定成功后\n旧手机的授权将失效", white);
  Text(root_, 100, 303, 280, "仅在你确认后开放绑定", muted);
  Button(root_, 85, 343, 148, 77, "取消", panel,
         [this] { Open(UiPage::Settings); });
  Button(root_, 243, 343, 152, 77, "允许绑定", 0x285A50, [this] {
    Send(UiAction::AllowPairing);
    Open(UiPage::Settings);
  });
}
void ProductUi::Update(const UiState &state) {
  if (Dial(state.dial) != Dial(state_.dial))
    repaint_ = true;
  // LV_LABEL_LONG_DOT modifies the displayed string. Compare the original
  // content so a truncated reply doesn't keep invalidating the voice card.
  const bool voice_text_changed = voice_status_ &&
      (state.transcript != state_.transcript || state.reply != state_.reply ||
       state.error != state_.error || state.processing != state_.processing);
  state_ = state;
  bool dragging = false;
  for (auto *slider : slider_objects_)
    if (slider && lv_slider_is_dragged(slider))
      dragging = true;
  if (repaint_ && !dragging)
    Build();
  else
    Paint(voice_text_changed);
}
void ProductUi::Paint(bool voice_text_changed) {
  if (voice_text_changed)
    PaintConversation();
  char text[192], battery[16];
  Battery(battery, sizeof(battery), state_.battery);
  const auto accent = accents[Dial(state_.dial)];
  if (settings_title_)
    Label(settings_title_, state_.settings_ok ? "设备设置" : "保存失败，请重试");
  if (level_hint_) {
    if (state_.pose_valid)
      std::snprintf(text, sizeof(text), "侧倾 %+.1f°   ·   俯仰 %+.1f°",
                    state_.roll, state_.pitch);
    Label(level_reading_, state_.pose_valid ? text : "--");
    const bool error = !state_.pose_valid ||
                       state_.level_status >= LevelStatus::Moving;
    lv_obj_set_style_text_color(level_hint_, lv_color_hex(error ? 0xFFB05A : green), 0);
    const char *hints[] = {"准备就绪",         "正在采样，请保持静止",
                           "已保存水平基准",   "检测到晃动，请重试",
                           "姿态传感器不可用", "保存失败，请重试"};
    Label(level_hint_, state_.level_status == LevelStatus::Ready && state_.has_reference && state_.pose_valid
                           ? "已保存水平基准"
                       : !state_.pose_valid ? "姿态传感器不可用"
                                          : hints[int(state_.level_status)]);
  }
  if (status_) {
    std::snprintf(text, sizeof(text), "%s  ·  %s",
                  !state_.ble ? "手机未连" : state_.authorized ? "手机已连" : "待验证",
                  !state_.ai_enabled ? "语音已关闭"
                  : state_.voice  ? "语音在线"
                  : state_.wifi ? "云端连接中"
                                : "等待配网");
    Label(status_, text);
  }
  if (main_value_) {
    const int d = Dial(state_.dial);
    if (d == 0) {
      if (state_.pose_valid)
        std::snprintf(text, sizeof(text), "%+.1f°", state_.roll);
      else
        std::snprintf(text, sizeof(text), "--");
    } else if (d >= 4)
      std::snprintf(text, sizeof(text), "%s", battery);
    else
      std::snprintf(text, sizeof(text), "%d%%",
                    std::clamp(state_.brightness, 0, 100));
    Label(main_value_, text);
  }
  if (horizon_line_) {
    if (!state_.pose_valid)
      lv_obj_add_flag(horizon_line_, LV_OBJ_FLAG_HIDDEN);
    else
      lv_obj_remove_flag(horizon_line_, LV_OBJ_FLAG_HIDDEN);
    const double a =
        std::clamp(double(state_.roll), -65., 65.) * 3.14159265 / 180.;
    const lv_point_precise_t first{int32_t(116 - 94 * std::cos(a)),
                                   int32_t(26 - 23 * std::sin(a))};
    const lv_point_precise_t last{int32_t(116 + 94 * std::cos(a)),
                                  int32_t(26 + 23 * std::sin(a))};
    if (!horizon_valid_ || first.x != horizon_points_[0].x ||
        first.y != horizon_points_[0].y || last.x != horizon_points_[1].x ||
        last.y != horizon_points_[1].y) {
      lv_obj_invalidate(horizon_line_);
      horizon_points_[0] = first;
      horizon_points_[1] = last;
      horizon_valid_ = true;
      lv_line_set_points(horizon_line_, horizon_points_, 2);
    }
  }
  if (secondary_) {
    int count = 0;
    for (int i = 0; i < 8; ++i)
      if ((state_.mask >> (4 * i)) & 7)
        ++count;
    if (Dial(state_.dial) == 0) {
      if (state_.pose_valid)
        std::snprintf(text, sizeof(text), "俯仰 %+.1f°  ·  电量 %s",
                      state_.pitch, battery);
      else
        std::snprintf(text, sizeof(text), "姿态不可用  ·  电量 %s", battery);
    } else {
      char lamp[32];
      if (state_.party)
        std::snprintf(lamp, sizeof(lamp), "娱乐模式");
      else
        std::snprintf(lamp, sizeof(lamp), "亮灯 %d / 8", count);
      if (Dial(state_.dial) >= 4)
        std::snprintf(text, sizeof(text), "%s  ·  白光 %d%%", lamp,
                      state_.brightness);
      else
        std::snprintf(text, sizeof(text), "%s  ·  电量 %s", lamp, battery);
    }
    if (state_.charging) std::snprintf(text + std::strlen(text), sizeof(text) - std::strlen(text), "  ·  充电中");
    Label(secondary_, text);
  }
  for (int i = 0; i < 23; ++i)
    if (track_segments_[i])
      lv_obj_set_style_arc_color(
          track_segments_[i],
          lv_color_hex(i * 100 < std::clamp(state_.brightness, 0, 100) * 23
                           ? accent
                           : 0x28303C),
          LV_PART_MAIN);
  if (voice_status_) {
    const char *status[] = {
        "连接后即可使用",   "准备就绪", "正在聆听",
        "正在处理，请稍候", "正在播报", "语音暂不可用"};
    const bool listening = state_.dialog && state_.phase == 2;
    // The capture gate sets idle_seconds to zero on speech onset. Ambient
    // noise and the idle timer must cause no panel writes between turns.
    const bool recording = listening && state_.idle_seconds == 0;
    const char *s = listening ? (recording ? "正在收音 · 说完自动发送" : "正在聆听 · 静默 30 秒退出")
                    : !state_.ai_enabled ? "语音已关闭，请在手机开启"
                    : !state_.factory_ready ? "设备等待出厂登记"
                    : !state_.wifi          ? "请先连接 Wi-Fi"
                    : !state_.voice         ? "正在连接语音服务"
                    : state_.phase == 3 && !state_.processing.empty()
                        ? state_.processing.c_str()
                        : status[std::clamp(state_.phase, 0, 5)];
    if (voice_status_text_ != s) {
      voice_status_text_ = s;
      Label(voice_status_, s);
    }
    if (voice_text_changed) {
      Label(transcript_, state_.transcript.empty() ? "请直接说话"
                                                   : state_.transcript.c_str());
      Label(reply_, !state_.error.empty() ? state_.error.c_str() : state_.reply.c_str());
    }
    if (lv_obj_has_state(mic_button_, LV_STATE_USER_1) != state_.dialog) {
      lv_obj_set_state(mic_button_, LV_STATE_USER_1, state_.dialog);
      Label(mic_label_, state_.dialog ? "退出对话" : "开始对话");
    }
    if (!conversation_) {
      const int level = recording ? std::clamp(state_.mic / 30, 0, 100) : 0;
      lv_bar_set_value(meter_, level, LV_ANIM_OFF);
    }
  }
  if (party_label_) Label(party_label_, state_.party ? "退出娱乐模式" : "开启娱乐模式");
  if (channel_buttons_[0]) {
    const char *names[] = {"白光", "日行", "黄光"};
    for (int i = 0; i < 3; ++i) {
      const bool on = !state_.party && (state_.mask & (uint32_t(1) << (selected_group_ * 4 + i)));
      std::snprintf(text, sizeof(text), "%s     %s", names[i], on ? "已开" : "已关");
      Label(lv_obj_get_child(channel_buttons_[i], 0), text);
      lv_obj_set_style_bg_color(channel_buttons_[i], lv_color_hex(on ? 0x205777 : panel), 0);
    }
  }
  if (slider_objects_[0]) {
    if (state_.party) lv_obj_add_state(slider_objects_[0], LV_STATE_DISABLED);
    else lv_obj_remove_state(slider_objects_[0], LV_STATE_DISABLED);
  }
  const int acts[] = {1, 3, 2, 4};
  for (int i = 0; i < 4; ++i)
    if (mode_buttons_[i]) {
      const bool active = !state_.party && state_.color == acts[i];
      lv_obj_set_style_bg_color(mode_buttons_[i],
                                lv_color_hex(active ? 0x28546A : panel), 0);
      lv_obj_set_style_border_color(mode_buttons_[i],
                                    lv_color_hex(active ? accent : line), 0);
      lv_obj_set_style_text_color(lv_obj_get_child(mode_buttons_[i], 0),
                                  lv_color_hex(active ? white : muted), 0);
    }
  if (modes_label_) {
    const char *modes[] = {"白光", "白光", "日行", "黄光", "爆闪"};
    std::snprintf(text, sizeof(text), "%s %d%%",
                  modes[std::clamp(state_.color, 1, 4)], state_.brightness);
    Label(modes_label_, state_.party ? "娱乐模式" : text);
  }
  for (int i = 0; i < 8; ++i)
    if (group_buttons_[i]) {
      const auto bits = (state_.mask >> (i * 4)) & 7;
      const bool flash = state_.flash & (1 << i), dim = state_.dim & (1 << i);
      const char *mode = state_.party         ? "娱乐模式"
                         : !bits              ? "关"
                         : flash && bits == 1 ? "爆闪"
                         : dim && bits == 3   ? "微亮"
                         : flash || dim       ? "自定义"
                         : bits == 4          ? "黄光"
                         : bits == 2          ? "日行"
                         : bits == 1          ? "白光"
                                              : "自定义";
      Label(group_labels_[i], mode);
      const uint32_t tint = state_.party || flash ? 0xFF767A
                            : bits == 4           ? 0xFFBC56
                            : bits == 2           ? green
                                                  : 0x91CAFF;
      auto *button = group_buttons_[i];
      lv_obj_set_style_bg_color(
          button, lv_color_hex(bits || state_.party ? 0x1C3042 : panel), 0);
      lv_obj_set_style_border_color(
          button, lv_color_hex(bits || state_.party ? tint : line), 0);
      lv_obj_set_style_text_color(
          group_labels_[i], lv_color_hex(bits || state_.party ? tint : muted),
          0);
    }
  const int values[] = {state_.brightness, state_.volume, state_.backlight};
  for (int i = 0; i < 3; ++i)
    if (slider_objects_[i] && !lv_slider_is_dragged(slider_objects_[i])) {
      lv_slider_set_value(slider_objects_[i], values[i], LV_ANIM_OFF);
      std::snprintf(text, sizeof(text), "%d%%",
                    int(lv_slider_get_value(slider_objects_[i])));
      Label(slider_values_[i], text);
    }
}
} // namespace spotlight
