#pragma once
#include "attitude.h"
#include "lvgl.h"
#include <cstdint>
#include <functional>
#include <string>

namespace spotlight {
enum class UiPage { Home, Voice, Lights, Modes, Settings, Pairing, Level, Channels, Batch };
enum class UiAction {
  VoiceStart,
  CancelVoice,
  GroupToggle,
  Channel,
  Party,
  Batch,
  Mode,
  Brightness,
  Dial,
  Volume,
  Backlight,
  AllowPairing,
  Calibrate
};
struct UiState {
  bool dialog = false;
  int idle_seconds = 0;
  int phase = 0, mic = 0, battery = -1, dial = 0;
  int brightness = 100, volume = 45, backlight = 80, color = 1;
  uint32_t mask = 0;
  uint8_t flash = 0, dim = 0;
  bool party = false, pose_valid = false, has_reference = false, settings_ok = true;
  LevelStatus level_status = LevelStatus::Ready;
  bool charging = false, authorized = false, ai_enabled = true;
  bool wifi = false, ble = false, activated = false, voice = false;
  bool factory_ready = false, bound = false, pairing = false;
  float roll = 0, pitch = 0;
  std::string transcript, reply, error;
  // Server processing.stage/message, supplied by the application.
  std::string processing;
};
class ProductUi {
public:
  void Init(std::function<void(UiAction, int)> action);
  void Update(const UiState &state);
  void Open(UiPage page);
  UiPage page() const { return page_; }
  int built_dial() const { return built_dial_; }
  UiPage built_page() const { return built_page_; }
  uint32_t render_generation() const { return render_generation_; }

private:
  void Build();
  void BuildHome();
  void BuildVoice();
  void BuildLights();
  void BuildModes();
  void BuildChannels();
  void BuildBatch();
  int selected_group_ = 0;
  lv_obj_t *channel_buttons_[3]{}, *party_label_ = nullptr;
  void BuildLevel();
  void BuildSettings();
  void BuildPairing();
  friend struct DialTemplate;
  void Return(UiPage page, const char *label);
  bool auxiliary_ = false;
  lv_obj_t *level_reading_ = nullptr, *settings_title_ = nullptr;
  lv_obj_t *modes_label_ = nullptr, *level_hint_ = nullptr;

  void Paint(bool voice_text_changed = true);
  lv_obj_t *Button(lv_obj_t *parent, int x, int y, int w, int h,
                   const char *text, uint32_t fill, std::function<void()> tap, bool compact = false);
  lv_obj_t *Slider(int y, const char *text, int value, UiAction action);
  void Send(UiAction action, int value = 0);
  void ShowConversation();
  void PaintConversation();
  UiPage page_ = UiPage::Home;
  UiState state_;
  std::string voice_status_text_;
  std::function<void(UiAction, int)> action_;
  lv_obj_t *root_ = nullptr, *status_ = nullptr, *main_value_ = nullptr;
  lv_obj_t *secondary_ = nullptr, *voice_status_ = nullptr,
           *transcript_ = nullptr;
  lv_obj_t *reply_ = nullptr, *mic_label_ = nullptr, *mic_button_ = nullptr;
  lv_obj_t *meter_ = nullptr, *group_buttons_[8]{}, *group_labels_[8]{};
  lv_obj_t *slider_values_[3]{};
  lv_obj_t *slider_objects_[3]{}, *mode_buttons_[4]{};
  lv_obj_t *track_segments_[23]{};
  lv_obj_t *horizon_line_ = nullptr;
  lv_point_precise_t horizon_points_[2]{};
  bool horizon_valid_ = false;
  int swipe_x_ = 0, swipe_y_ = 0;
  bool swipe_active_ = false;
  lv_obj_t *conversation_ = nullptr, *conversation_transcript_ = nullptr;
  lv_obj_t *conversation_reply_ = nullptr, *conversation_heading_ = nullptr;
  bool repaint_ = true;
  int built_dial_ = -1;
  UiPage built_page_ = UiPage::Home;
  uint32_t render_generation_ = 0;
};
} // namespace spotlight
