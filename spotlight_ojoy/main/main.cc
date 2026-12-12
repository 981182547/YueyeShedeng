#include "attitude.h"
#include "ble_uart.h"
#include "conversation_gate.h"
#include "cJSON.h"
#include "esp_crt_bundle.h"
#include "esp_event.h"
#include "esp_log.h"
#include "esp_mac.h"
#include "esp_netif.h"
#include "esp_timer.h"
#include "esp_websocket_client.h"
#include "esp_wifi.h"
#include "esp_heap_caps.h"
#include "freertos/queue.h"
#include "freertos/idf_additions.h"
#include "hardware.h"
#include "identity.h"
#include "light_state.h"
#include "nvs.h"
#include "nvs_flash.h"
#include "talk_request.h"
#include "ui/port.h"
#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

namespace {
static_assert(CONFIG_FREERTOS_NUMBER_OF_CORES == 2,
              "OJoy requires both CPU cores");
static_assert(CONFIG_ESP_MAIN_TASK_AFFINITY == 1, "OJoy UI must run on core 1");
constexpr char TAG[] = "SPOTLIGHT";
constexpr int kSamples = 480;
enum Phase { Offline, Idle, Listening, Thinking, Speaking, Error };
std::atomic<Phase> phase{Offline};
std::atomic<bool> wifi_up{false}, ws_up{false}, ending{false};
std::atomic<bool> reconnect{true}, report_dirty{true};
spotlight::TalkRequest talk;
std::atomic<bool> dialog{false}, return_home{false}, first_turn{false};
std::atomic<int> idle_seconds{0};
std::atomic<bool> retry_silence{false};
std::atomic<uint32_t> farewell_turn{0};
std::atomic<int64_t> farewell_until{0};
std::atomic<int> requested_dial{0}, displayed_dial{-1}, display_light{80};
std::atomic<int> selected_mode{1}, battery{-1};
struct Instrument {
  spotlight::Pose pose;
  spotlight::LevelStatus status = spotlight::LevelStatus::Ready;
  uint32_t request = 0;
  bool calibrated = false;
  uint32_t operation = 0;
};
Instrument instrument;
std::mutex instrument_mutex;
std::atomic<int> applied_screen{-1}, applied_volume{-1};
std::atomic<bool> instrument_dirty{true};
std::atomic<uint32_t> level_request{0};
constexpr uint32_t kLocalLevel = 0xffffffffu;
bool RequestLevel(uint32_t id) {
  uint32_t empty = 0;
  if (!level_request.compare_exchange_strong(empty, id)) return false;
  instrument_dirty = true;
  return true;
}
std::atomic<bool> settings_dirty{false}, settings_ok{true};
std::atomic<bool> light_dirty{true}, wifi_dirty{true};
std::atomic<bool> wifi_configured{false}, scanning{false};
esp_netif_t *station = nullptr;
std::atomic<int> level{0};
std::atomic<int> wifi_state{0};
std::atomic<int64_t> wifi_trial_until{0};
// Only the control task starts connections after boot. A zero deadline means
// connected, connecting, or no network configured. Retry after a failure event.
std::atomic<int64_t> wifi_retry_at{0};
std::atomic<unsigned> wifi_failures{0};
std::atomic<bool> charging{false};
std::atomic<bool> ai_enabled{true};
std::atomic<bool> activated{false}, factory_ready{false},
    local_authorized{false};
std::atomic<int64_t> pairing_until{0};
ojoy::Devices devices;
ojoy::Screen screen;
ojoy::Audio audio;
spotlight::LightState lights;
std::mutex state_mutex, socket_mutex, config_mutex, ui_mutex;
// Never acquire socket_mutex or perform network/BLE I/O with voice_mutex held.
// Gesture publication and inbound state/RPC commits share this short critical
// section.
std::mutex voice_mutex;
spotlight::VoiceSession voice_session;
std::atomic<uint32_t> socket_epoch{0};
// ws_up means an acknowledged session. TCP upgrade alone is not enough.
int64_t hello_deadline = 0; // voice_mutex
bool socket_events_enabled = false; // voice_mutex; disable before stop/destroy.
struct SocketContext {
  uint32_t epoch = 0;
  int opcode = 0;
  std::vector<uint8_t> fragment;
} socket_context; // WebSocket task only; reset by NetworkTask after destroy.
std::string transcript, reply, ui_error, processing;
std::string ssid, password, server = identity::kServer, token, device_id;
std::string owner_id, ble_nonce, pending_id, pending_nonce, pending_client;
int64_t pending_until = 0;
esp_websocket_client_handle_t socket_client = nullptr;
QueueHandle_t controls, playback;
struct Pcm {
  uint16_t bytes;
  int16_t samples[1024];
};
struct Control {
  uint8_t op;
  std::vector<uint8_t> data;
  uint32_t epoch = 0;
};

std::string String(cJSON *json, const char *key) {
  auto *item = cJSON_GetObjectItemCaseSensitive(json, key);
  return cJSON_IsString(item) ? item->valuestring : "";
}
int Number(cJSON *json, const char *key, int fallback = 0) {
  auto *item = cJSON_GetObjectItemCaseSensitive(json, key);
  return cJSON_IsNumber(item) ? item->valueint : fallback;
}
std::string Encode(cJSON *json) {
  char *raw = cJSON_PrintUnformatted(json);
  std::string text = raw ? raw : "{}";
  cJSON_free(raw);
  return text;
}
// NetworkTask is the only task allowed to replace or destroy the client.
// A rejected stale write must never tear down a newer connection.
void FailSocket(uint32_t epoch, const char *reason);
bool SendText(const std::string &text, uint32_t epoch,
              uint32_t generation = 0, bool hello = false) {
  bool sent;
  {
    std::lock_guard<std::mutex> guard(socket_mutex);
    if (!epoch || epoch != socket_epoch.load() || (!hello && !ws_up) ||
        (generation && !talk.AcceptsTurn(generation)))
      return false;
    sent = socket_client && esp_websocket_client_is_connected(socket_client) &&
           esp_websocket_client_send_text(socket_client, text.data(), text.size(),
                                          pdMS_TO_TICKS(500)) == int(text.size());
  }
  if (!sent) FailSocket(epoch, hello ? "hello write" : "control write");
  return sent;
}
void SendJson(cJSON *json, uint32_t epoch) {
  SendText(Encode(json), epoch);
  cJSON_Delete(json);
}
void BleJson(uint8_t op, cJSON *json) {
  auto text = Encode(json);
  cJSON_Delete(json);
  OJoyBle::Send(op, {text.begin(), text.end()});
}
void UpdateEvent(const char *event, const std::string &text) {
  {
    std::lock_guard<std::mutex> guard(ui_mutex);
    if (!std::strcmp(event, "stt")) {
      transcript = text;
      ui_error.clear();
    } else if (!std::strcmp(event, "reply"))
      reply = text;
    else if (!std::strcmp(event, "processing"))
      processing = text;
    else if (!std::strcmp(event, "error"))
      ui_error = text;
  }
}
void NotifyEvent(const char *event, const std::string &text,
                 uint32_t turn = 0) {
  auto *json = cJSON_CreateObject();
  cJSON_AddStringToObject(json, "event", event);
  cJSON_AddStringToObject(json, "text", text.c_str());
  cJSON_AddNumberToObject(
      json, "turn",
      turn ? turn : spotlight::TalkRequest::Generation(talk.Get()));
  BleJson(0x3b, json);
}
void Event(const char *event, const std::string &text = "") {
  UpdateEvent(event, text);
  NotifyEvent(event, text);
}
void VoiceStatus(uint32_t generation, Phase next, const char *event = nullptr,
                 const std::string &text = "") {
  {
    std::lock_guard<std::mutex> guard(voice_mutex);
    if (!talk.AcceptsTurn(generation))
      return;
    phase = next;
    if (next == Error) dialog = false;
    if (event)
      UpdateEvent(event, text);
  }
  if (event)
    NotifyEvent(event, text, generation);
}
// Caller holds voice_mutex. Invalidate queued jobs before publishing offline.
void DisconnectVoice() {
  ++socket_epoch;
  if (dialog) {
    std::lock_guard<std::mutex> ui_guard(ui_mutex);
    ui_error = "正在连接语音服务";
    processing.clear();
  }
  voice_session.Close();
  hello_deadline = 0;
  report_dirty = true;
  ws_up = false;
  dialog = false;
  farewell_turn = 0;
  talk.ResetLink();
  phase = Offline;
  ending = true;
}
void FailSocketLocked(uint32_t epoch, const char *reason, int code = 0) {
  if (!socket_events_enabled || !epoch || epoch != socket_epoch.load()) return;
  ESP_LOGW(TAG, "Voice WS down epoch=%u reason=%s code=%d phase=%d wifi=%d",
           unsigned(epoch), reason, code, int(phase.load()), int(wifi_up.load()));
  socket_events_enabled = false;
  DisconnectVoice();
  reconnect = true;
}
void FailSocket(uint32_t epoch, const char *reason) {
  std::lock_guard<std::mutex> guard(voice_mutex);
  FailSocketLocked(epoch, reason);
}
bool Save(const char *key, const std::string &value) {
  nvs_handle_t nvs;
  if (nvs_open("spotlight", NVS_READWRITE, &nvs) != ESP_OK) return false;
  const bool ok = nvs_set_str(nvs, key, value.c_str()) == ESP_OK &&
                  nvs_commit(nvs) == ESP_OK;
  nvs_close(nvs);
  return ok;
}
bool SaveUiSettings() {
  int brightness;
  {
    std::lock_guard<std::mutex> guard(state_mutex);
    brightness = lights.brightness;
  }
  const int dial = displayed_dial.load();
  if (dial < 0) return false;
  nvs_handle_t nvs;
  if (nvs_open("spotlight", NVS_READWRITE, &nvs) != ESP_OK)
    return false;
  const auto save = [&](const char *key, int value) {
    return nvs_set_str(nvs, key, std::to_string(value).c_str()) == ESP_OK;
  };
  const bool ok = save("dial", dial) && save("white", brightness) && save("volume", audio.volume) &&
                  save("backlight", display_light) && save("mode", selected_mode) &&
                  nvs_commit(nvs) == ESP_OK;
  nvs_close(nvs);
  return ok;
}
std::string Load(const char *key, const char *fallback = "") {
  nvs_handle_t nvs;
  size_t length = 0;
  if (nvs_open("spotlight", NVS_READONLY, &nvs) != ESP_OK)
    return fallback;
  std::string result = fallback;
  if (nvs_get_str(nvs, key, nullptr, &length) == ESP_OK && length > 0 &&
      length < 2048) {
    result.resize(length);
    nvs_get_str(nvs, key, result.data(), &length);
    result.resize(length - 1);
  }
  nvs_close(nvs);
  return result;
}
Instrument ReadInstrument();
void AddPose(cJSON *out, const spotlight::Pose &pose);
cJSON *Snapshot() {
  std::lock_guard<std::mutex> guard(state_mutex);
  auto *json = cJSON_CreateObject();
  cJSON_AddNumberToObject(json, "brightness", lights.brightness);
  cJSON_AddNumberToObject(json, "ch_mask", lights.mask);
  cJSON_AddNumberToObject(json, "flash_mask", lights.flash);
  cJSON_AddNumberToObject(json, "dim_mask", lights.dim);
  cJSON_AddBoolToObject(json, "party", lights.party);
  cJSON_AddNumberToObject(json, "mode", selected_mode.load());
  const int pct = battery.load();
  if (pct >= 0) cJSON_AddNumberToObject(json, "battery_pct", pct);
  AddPose(json, ReadInstrument().pose);
  cJSON_AddBoolToObject(json, "has_camp_module", false);
  cJSON_AddBoolToObject(json, "test_board", true);
  cJSON_AddBoolToObject(json, "front_linked", false);
  return json;
}
bool Apply(cJSON *array) {
  if (!cJSON_IsArray(array) || cJSON_GetArraySize(array) < 1 || cJSON_GetArraySize(array) > 16)
    return false;
  std::lock_guard<std::mutex> guard(state_mutex);
  auto next = lights;
  int mode = 0;
  cJSON *action = nullptr;
  cJSON_ArrayForEach(action, array) {
    const std::string kind = String(action, "type");
    if (kind == "group_set") {
      const int groups = Number(action, "groups", -1),
                act = Number(action, "act", -1);
      if (groups < 1 || groups > 255 || act < 0 || act > 5)
        return false;
      next.Group(groups, act);
      if (act >= 1 && act <= 4)
        mode = act;
    } else if (kind == "brightness") {
      int duty = Number(action, "duty", -1);
      if (duty < 0 || duty > 100)
        return false;
      next.brightness = duty;
    } else if (kind == "all_off") {
      next.Group(255, 0);
    } else if (kind == "party") {
      auto *on = cJSON_GetObjectItem(action, "on");
      if (!cJSON_IsBool(on)) return false;
      next.party = cJSON_IsTrue(on);
    } else
      return false; // Never execute motor/unknown actions by voice.
  }
  if (lights.brightness != next.brightness) settings_dirty = true;
  lights = next;
  if (mode) {
    selected_mode = mode;
    settings_dirty = true;
  }
  light_dirty = true;
  report_dirty = true;
  return true;
}
// Caller holds voice_mutex. Invalidate pending replies before leaving the page.
void EndDialog(bool home, bool goodbye = true) {
  const bool say_bye = goodbye && dialog && ws_up && ai_enabled;
  dialog = false;
  talk.Cancel();
  farewell_until = esp_timer_get_time() + 9000000;
  farewell_turn = say_bye ? spotlight::TalkRequest::Generation(talk.Get()) : 0;
  phase = ws_up ? Idle : Offline;
  ending = true;
  xQueueReset(playback);
  gpio_set_level(ojoy::kAmp, 0);
  if (home) return_home = true;
}
void StartDialog() {
  if (!ai_enabled) {
    Event("error", "AI语音已关闭，请在App中启用");
    return;
  }
  std::unique_lock<std::mutex> guard(voice_mutex);
  if (!ws_up || phase == Offline) {
    guard.unlock();
    Event("error", wifi_up ? "正在连接语音服务" : "请先连接 Wi-Fi");
    return;
  }
  if (dialog || !ai_enabled) return;
  {
    std::lock_guard<std::mutex> guard(ui_mutex);
    transcript.clear();
    reply.clear();
    ui_error.clear();
    processing.clear();
  }
  farewell_turn = 0;
  xQueueReset(playback);
  gpio_set_level(ojoy::kAmp, 0);
  ending = false;
  retry_silence = false;
  first_turn = true;
  idle_seconds = 30;
  talk.Press();
  phase = Listening;
  dialog = true;
}
void ScheduleWifiRetry() {
  if (!wifi_configured) return;
  const auto failures = std::min(4u, wifi_failures.fetch_add(1));
  const int delay_s = wifi_trial_until ? 2 : std::min(30, 2 << failures);
  wifi_retry_at = esp_timer_get_time() + delay_s * 1000000LL;
}
void ConnectWifi() {
  wifi_retry_at = 0;
  const auto rc = esp_wifi_connect();
  if (rc != ESP_OK) {
    ESP_LOGW(TAG, "Wi-Fi connect rejected: %s", esp_err_to_name(rc));
    ScheduleWifiRetry();
  }
}
void WifiConfig() {
  wifi_config_t cfg{};
  {
    std::lock_guard<std::mutex> guard(config_mutex);
    std::memcpy(cfg.sta.ssid, ssid.data(), std::min(sizeof(cfg.sta.ssid), ssid.size()));
    std::strncpy(reinterpret_cast<char *>(cfg.sta.password), password.c_str(),
                 sizeof(cfg.sta.password) - 1);
  }
  wifi_configured = false;
  wifi_retry_at = 0;
  wifi_failures = 0;
  esp_wifi_disconnect();
  wifi_up = false;
  wifi_state = 1;
  wifi_dirty = true;
  wifi_configured = true;
  if (esp_wifi_set_config(WIFI_IF_STA, &cfg) == ESP_OK) {
    ConnectWifi();
  } else {
    wifi_configured = false;
    wifi_state = 0;
    ESP_LOGW(TAG, "Unable to apply Wi-Fi configuration");
  }
}
void Enqueue(uint8_t op, std::vector<uint8_t> data);
void WifiEvent(void *, esp_event_base_t base, int32_t id, void *data) {
  if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) {
    wifi_up = true;
    wifi_retry_at = 0;
    wifi_failures = 0;
    wifi_state = 2;
    Enqueue(0xf5, {});
    wifi_dirty = true;
    report_dirty = true;
    reconnect = true;
  } else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_CONNECTED) {
    wifi_retry_at = 0; // Wait for DHCP, never restart association here.
  } else if (base == WIFI_EVENT && id == WIFI_EVENT_SCAN_DONE) {
    scanning = false;
    Enqueue(0xf4, {});
  } else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_DISCONNECTED) {
    wifi_up = false;
    wifi_dirty = true;
    const auto reason =
        static_cast<wifi_event_sta_disconnected_t *>(data)->reason;
    ESP_LOGW(TAG, "Wi-Fi disconnected reason=%d", int(reason));
    // An intentional disconnect from WifiConfig can arrive after the new
    // attempt started. It must not schedule a competing association.
    if (reason != WIFI_REASON_ASSOC_LEAVE)
      ScheduleWifiRetry();
    wifi_state = (reason == WIFI_REASON_AUTH_FAIL ||
                  reason == WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT ||
                  reason == WIFI_REASON_HANDSHAKE_TIMEOUT)
                     ? 3
                     : 0;
    std::lock_guard<std::mutex> guard(voice_mutex);
    DisconnectVoice();
  }
}
void QueueControl(uint8_t op, std::vector<uint8_t> data, uint32_t epoch) {
  auto *job = new Control{op, std::move(data), epoch};
  if (xQueueSend(controls, &job, 0) != pdTRUE) {
    ESP_LOGE(TAG, "Control queue full op=%02x", op);
    delete job;
  }
}
void Enqueue(uint8_t op, std::vector<uint8_t> data) {
  QueueControl(op, std::move(data), 0);
}
void SocketEvent(void *context, esp_event_base_t, int32_t id, void *event) {
  auto *connection = static_cast<SocketContext *>(context);
  auto *data = static_cast<esp_websocket_event_data_t *>(event);
  uint32_t epoch;
  {
    std::lock_guard<std::mutex> guard(voice_mutex);
    if (!socket_events_enabled)
      return;
    if (id == WEBSOCKET_EVENT_CONNECTED) {
      connection->epoch = ++socket_epoch;
      dialog = false;
      voice_session.Open(connection->epoch);
      talk.ResetLink();
      phase = Offline;
      ws_up = false;
      hello_deadline = esp_timer_get_time() + 8000000;
      ESP_LOGI(TAG, "Voice WS connected epoch=%u, awaiting hello",
               unsigned(connection->epoch));
    }
    epoch = connection->epoch;
    if (id == WEBSOCKET_EVENT_DISCONNECTED || id == WEBSOCKET_EVENT_ERROR ||
        id == WEBSOCKET_EVENT_CLOSED || id == WEBSOCKET_EVENT_FINISH) {
      if (!epoch) {
        // Connection failed before the upgrade. Do not wait for activation expiry.
        ESP_LOGW(TAG, "Voice WS connect failed event=%d", int(id));
        socket_events_enabled = false;
        reconnect = true;
      } else {
        FailSocketLocked(epoch, "transport", int(id));
      }
      return;
    }
    if (!epoch || epoch != socket_epoch.load()) return;
    if (id == WEBSOCKET_EVENT_DATA && data->op_code == 8) {
      int code = 0;
      if (data->payload_offset == 0 && data->data_len >= 2) {
        auto *p = reinterpret_cast<const uint8_t *>(data->data_ptr);
        code = (int(p[0]) << 8) | p[1];
      }
      FailSocketLocked(epoch, "peer close", code);
      return;
    }
  }
  if (id == WEBSOCKET_EVENT_CONNECTED) {
    connection->fragment.clear();
    QueueControl(0xf1, {}, epoch);
  } else if (id == WEBSOCKET_EVENT_DATA) {
    auto &fragment = connection->fragment;
    auto &opcode = connection->opcode;
    if (data->op_code == 9 || data->op_code == 10)
      return;
    if (data->payload_offset == 0) {
      fragment.clear();
      opcode = data->op_code;
    }
    if (data->payload_len > 16384 ||
        data->payload_offset != static_cast<int>(fragment.size()))
      return;
    fragment.insert(fragment.end(), data->data_ptr,
                    data->data_ptr + data->data_len);
    if (fragment.size() != static_cast<size_t>(data->payload_len))
      return;
    if (opcode == 1)
      QueueControl(0xf0, std::move(fragment), epoch);
    else if (opcode == 2 && fragment.size() <= 2048 &&
             fragment.size() % 2 == 0 && phase == Speaking) {
      Pcm pcm{};
      pcm.bytes = fragment.size();
      std::memcpy(pcm.samples, fragment.data(), pcm.bytes);
      if (xQueueSend(playback, &pcm, pdMS_TO_TICKS(100)) != pdTRUE) {
        dialog = false;
        phase = Error;
        ending = true;
        QueueControl(0xf8, {}, spotlight::TalkRequest::Generation(talk.Get()));
      }
    }
  }
}
void HandleSocket(cJSON *json, uint32_t epoch) {
  const auto kind = String(json, "type"), session = String(json, "session_id");
  const int turn = Number(json, "turn", -1);
  std::unique_lock<std::mutex> guard(voice_mutex);
  if (!epoch || epoch != socket_epoch.load() || !socket_events_enabled)
    return;
  if (kind == "hello") {
    if (!hello_deadline || !voice_session.Hello(epoch, session))
      return;
    hello_deadline = 0;
    phase = Idle;
    ws_up = true;
    report_dirty = true;
    {
      std::lock_guard<std::mutex> ui_guard(ui_mutex);
      ui_error.clear();
      processing.clear();
    }
    ESP_LOGI(TAG, "Voice WS ready epoch=%u", unsigned(epoch));
    guard.unlock();
    NotifyEvent("connected", "");
    return;
  }
  if (!voice_session.Matches(epoch, session))
    return;
  // A cancelled turn can play a single farewell, never apply a command.
  if (kind == "goodbye") {
    if (turn <= 0 || farewell_turn != uint32_t(turn) || dialog || !ai_enabled ||
        esp_timer_get_time() >= farewell_until) return;
    if (String(json, "state") == "start") {
      xQueueReset(playback);
      ending = false;
      phase = Speaking;
    } else {
      ending = true;
      farewell_turn = 0;
    }
    return;
  }
  const bool current = voice_session.Accepts(epoch, session, turn, talk);
  if (kind == "get_state" || kind == "apply") {
    // The commit is serialized with Press/Cancel; no network I/O under this
    // lock.
    const bool okay = current && (kind == "get_state" ||
                                  Apply(cJSON_GetObjectItem(json, "actions")));
    auto *ack = cJSON_CreateObject();
    cJSON_AddStringToObject(ack, "type", "ack");
    cJSON_AddNumberToObject(ack, "id", Number(json, "id"));
    cJSON_AddNumberToObject(ack, "turn", turn);
    cJSON_AddStringToObject(ack, "session_id", session.c_str());
    cJSON_AddBoolToObject(ack, "ok", okay);
    if (current)
      cJSON_AddItemToObject(ack, "state", Snapshot());
    else
      cJSON_AddStringToObject(ack, "error", "stale_turn");
    guard.unlock();
    SendJson(
        ack,
        epoch); // Recheck epoch inside socket_mutex, including negative ACKs.
    return;
  }
  if (!current)
    return;
  const char *event_name = nullptr;
  std::string event_text;
  if (kind == "no_speech") {
    talk.ReleaseIf(turn);
    retry_silence = true;
    phase = Idle;
    return;
  }
  if (kind == "conversation_exit") {
    EndDialog(true);
    return;
  }
  if (kind == "recording_stop") {
    talk.ReleaseIf(turn);
    phase = Thinking;
  } else if (kind == "stt") {
    talk.ReleaseIf(turn);
    {
      std::lock_guard<std::mutex> ui_guard(ui_mutex);
      reply.clear();
    }
    phase = Thinking;
    event_name = "stt";
    event_text = String(json, "text");
  } else if (kind == "processing") {
    event_name = "processing";
    event_text = String(json, "message");
  } else if (kind == "tts") {
    const auto state = String(json, "state");
    if (state == "start") {
      talk.ReleaseIf(turn);
      ending = false;
      xQueueReset(playback);
      phase = Speaking;
    } else if (state == "stop") {
      talk.ReleaseIf(turn);
      ending = true;
      if (phase != Speaking)
        phase = Idle;
    } else if (state == "sentence_start") {
      event_name = "reply";
      event_text = String(json, "text");
    }
  } else if (kind == "alert") {
    dialog = false;
    talk.ReleaseIf(turn);
    phase = Error;
    event_name = "error";
    event_text = String(json, "message");
  }
  if (event_name)
    UpdateEvent(event_name, event_text);
  guard.unlock();
  if (event_name)
    NotifyEvent(event_name, event_text, turn);
}
void Handle(uint8_t op, const std::vector<uint8_t> &data, uint32_t epoch) {
  if (op == 0xf9) {
    const auto due = wifi_retry_at.load();
    if (due && esp_timer_get_time() >= due && wifi_configured &&
        !wifi_up && !scanning && !OJoyBle::Handshaking())
      ConnectWifi();
    return;
  }
  if (op == 0xf5) {
    // Keep the last working network through a failed credentials change.
    wifi_ap_record_t ap{};
    if (!wifi_up || esp_wifi_sta_get_ap_info(&ap) != ESP_OK) return;
    bool ok = false;
    {
      std::lock_guard<std::mutex> guard(config_mutex);
      if (ssid.empty() || ssid != reinterpret_cast<const char *>(ap.ssid)) return;
      wifi_trial_until = 0;
      nvs_handle_t nvs;
      if (nvs_open("spotlight", NVS_READWRITE, &nvs) == ESP_OK) {
        ok = nvs_set_str(nvs, "ssid", ssid.c_str()) == ESP_OK &&
             nvs_set_str(nvs, "password", password.c_str()) == ESP_OK &&
             nvs_commit(nvs) == ESP_OK;
        nvs_close(nvs);
      }
    }
    if (!ok) Event("wifi_error", "网络已连接，但未能保存配网信息");
    return;
  }
  if (op == 0xf8) {
    NotifyEvent("error", "语音播放中断，请重试", epoch);
    return;
  }
  if (op == 0xf7) {
    Event("dial_busy");
    return;
  }
  if (op == 0xf6) {
    // This task serializes credential updates and rollback. Recheck after
    // queueing so a newer trial or a successful DHCP lease wins.
    const auto until = wifi_trial_until.load();
    if (!until || esp_timer_get_time() < until || wifi_up) return;
    wifi_trial_until = 0;
    const auto saved = Load("ssid");
    if (saved.empty()) return;
    {
      std::lock_guard<std::mutex> guard(config_mutex);
      ssid = saved;
      password = Load("password");
    }
    WifiConfig();
    Event("wifi_error", "新网络连接失败，正在恢复上次可用的网络");
    return;
  }
  if (op == 0xf4) {
    uint16_t count = 12;
    wifi_ap_record_t results[12]{};
    if (esp_wifi_scan_get_ap_records(&count, results) != ESP_OK)
      count = 0;
    auto *list = cJSON_CreateArray();
    for (int i = 0; i < count; ++i) {
      auto *ap = cJSON_CreateObject();
      cJSON_AddStringToObject(ap, "s",
                              reinterpret_cast<char *>(results[i].ssid));
      cJSON_AddNumberToObject(ap, "r", results[i].rssi);
      cJSON_AddNumberToObject(ap, "e", results[i].authmode != WIFI_AUTH_OPEN);
      cJSON_AddItemToArray(list, ap);
    }
    BleJson(0x31, list);
    return;
  }
  if (op == 0xf2) {
    light_dirty = wifi_dirty = instrument_dirty = true;
    std::lock_guard<std::mutex> guard(config_mutex);
    local_authorized = false;
    ble_nonce = identity::Random(32);
    pending_id.clear();
    report_dirty = true;
    return;
  }
  if (op == 0xf3) {
    pairing_until = esp_timer_get_time() + 120000000;
    report_dirty = true;
    Event("pairing_open", "已允许新手机绑定，2 分钟内有效");
    return;
  }
  if (op == 0xf1) {
    SendText("{\"type\":\"hello\",\"version\":1,\"audio_params\":{\"format\":"
             "\"pcm\",\"sample_rate\":16000,\"channels\":1}}",
             epoch, 0, true);
    return;
  }
  cJSON *json =
      data.empty()
          ? nullptr
          : cJSON_ParseWithLength(reinterpret_cast<const char *>(data.data()),
                                  data.size());
  if (op == 0x3c && json) {
    std::lock_guard<std::mutex> guard(config_mutex);
    const auto id = String(json, "challenge_id"), nonce = String(json, "nonce"),
               client = String(json, "client_id"),
               receipt = String(json, "receipt");
    const auto now = esp_timer_get_time();
    if (!identity::Hex(id, 32) || !identity::Hex(nonce, 64) ||
        !identity::Hex(client, 32)) {
      cJSON_Delete(json);
      return;
    }
    if (!receipt.empty()) {
      if (id == pending_id && nonce == pending_nonce &&
          client == pending_client && now < pending_until &&
          identity::Equal(
              receipt, identity::Sign(identity::Message("bound", device_id, id,
                                                        nonce, client)))) {
        if (owner_id != client && !Save("owner", client)) {
          Event("bind_failed");
          cJSON_Delete(json);
          return;
        }
        owner_id = client;
        local_authorized = true;
        pairing_until = 0;
        pending_id.clear();
        report_dirty = true;
        auto *ack = cJSON_CreateObject();
        cJSON_AddStringToObject(ack, "event", "bound");
        cJSON_AddStringToObject(ack, "challenge_id", id.c_str());
        BleJson(0x3b, ack);
      }
    } else if (factory_ready && activated &&
               (now < pairing_until ||
                (client == owner_id && local_authorized))) {
      pending_id = id;
      pending_nonce = nonce;
      pending_client = client;
      pending_until = now + 120000000;
      auto *response = cJSON_CreateObject();
      cJSON_AddStringToObject(response, "event", "binding_proof");
      cJSON_AddStringToObject(response, "challenge_id", id.c_str());
      cJSON_AddStringToObject(
          response, "proof",
          identity::Sign(
              identity::Message("bind", device_id, id, nonce, client))
              .c_str());
      BleJson(0x3b, response);
    } else
      Event("pairing_required");
    cJSON_Delete(json);
    return;
  }
  if (op == 0x3d && json) {
    std::lock_guard<std::mutex> guard(config_mutex);
    const auto client = String(json, "client_id"),
               proof = String(json, "proof");
    if (!owner_id.empty() && client == owner_id &&
        identity::Equal(proof,
                        identity::SignWith(identity::Sign("owner|" + owner_id),
                                           "local|" + device_id + "|" +
                                               ble_nonce + "|" + client))) {
      local_authorized = true;
      report_dirty = true;
      // A fresh nonce is generated for every BLE connection.
      Event("local_ready");
    } else
      Event("pairing_required");
    cJSON_Delete(json);
    return;
  }
  const bool provisioning = op == 0x32 && esp_timer_get_time() < pairing_until;
  if (op < 0xf0 && op != 0x15 && op != 0x30 && !local_authorized &&
      !provisioning) {
    Event("pairing_required");
    cJSON_Delete(json);
    return;
  }
  if (op == 0xf0 && json) {
    HandleSocket(json, epoch);
  } else if (op == 0x18 && json) {
    const int req = Number(json, "req");
    const bool ok = req > 0 && Apply(cJSON_GetObjectItem(json, "actions"));
    auto *ack = Snapshot();
    cJSON_AddStringToObject(ack, "event", "light_ack");
    cJSON_AddNumberToObject(ack, "req", req);
    cJSON_AddBoolToObject(ack, "ok", ok);
    BleJson(0x3b, ack);
  } else if (op == 0x3e && json) {
    const auto network = String(json, "ssid");
    bool ok = false;
    {
      std::lock_guard<std::mutex> guard(config_mutex);
      nvs_handle_t nvs;
      if (!network.empty() && network == ssid &&
          nvs_open("spotlight", NVS_READWRITE, &nvs) == ESP_OK) {
        const auto erase = [&](const char *key) {
          const auto result = nvs_erase_key(nvs, key);
          return result == ESP_OK || result == ESP_ERR_NVS_NOT_FOUND;
        };
        ok = erase("ssid") && erase("password") && nvs_commit(nvs) == ESP_OK;
        nvs_close(nvs);
        if (ok) {
          wifi_trial_until = 0;
          wifi_configured = false;
          wifi_retry_at = 0;
          ssid.clear();
          password.clear();
        }
      }
    }
    if (ok) {
      esp_wifi_disconnect();
      wifi_config_t empty{};
      esp_wifi_set_config(WIFI_IF_STA, &empty);
      wifi_up = false;
      wifi_state = 0;
      wifi_dirty = report_dirty = true;
    }
    auto *ack = cJSON_CreateObject();
    cJSON_AddStringToObject(ack, "event", "wifi_forgot");
    cJSON_AddBoolToObject(ack, "ok", ok);
    cJSON_AddNumberToObject(ack, "req", Number(json, "req"));
    BleJson(0x3b, ack);
  } else if (op == 0x3a) {
    Event("error", "服务入口由产品固件管理，无需填写口令");
  } else if (op == 0x32 && json) {
    const auto network = String(json, "ssid"), key = String(json, "pwd");
    if (!network.empty() && network.size() <= 32 && key.size() <= 63) {
      {
        std::lock_guard<std::mutex> guard(config_mutex);
        ssid = network;
        password = key;
        wifi_trial_until = esp_timer_get_time() + 20000000;
      }
      WifiConfig();
    } else {
      Event("wifi_error", "请检查热点名称和密码长度");
    }
  } else if (op == 0x39 && json) {
    auto *ack = cJSON_CreateObject();
    const int revision = Number(json, "req");
    cJSON_AddNumberToObject(ack, "req", revision);
    cJSON_DeleteItemFromObject(json, "req");
    const auto encoded = Encode(json);
    if (!cJSON_IsBool(cJSON_GetObjectItem(json, "enabled")) ||
        (Load("ai_config") != encoded && !Save("ai_config", encoded))) {
      cJSON_AddStringToObject(ack, "event", "ai_save_failed");
      BleJson(0x3b, ack);
      cJSON_Delete(json);
      return;
    }
    ai_enabled = cJSON_IsTrue(cJSON_GetObjectItem(json, "enabled"));
    if (!ai_enabled) {
      std::lock_guard<std::mutex> guard(voice_mutex);
      EndDialog(false, false);
    }
    cJSON_AddStringToObject(ack, "event", "ai_saved");
    BleJson(0x3b, ack);
    report_dirty = true;
  } else if (op == 0x37 && (data.empty() || data.size() == 4)) {
    uint32_t id = 0;
    for (auto byte : data)
      id = (id << 8) | byte;
    if (!RequestLevel(id ? id : kLocalLevel)) {
      auto *busy = cJSON_CreateObject();
      cJSON_AddStringToObject(busy, "event", "level_busy");
      cJSON_AddNumberToObject(busy, "req", id);
      BleJson(0x3b, busy);
    }
  } else if (op == 0x22 && data.size() == 8 && !data[5] && data[6] >= 5 &&
             data[6] <= 100) {
    display_light = data[6];
    settings_dirty = true;
  } else if (op == 0x23 && data.size() == 2 && data[1] <= 100) {
    if (data[0] == 1 && data[1] >= 5)
      display_light = data[1];
    else if (data[0] == 2)
      audio.SetVolume(data[1]);
    settings_dirty = true;
  } else if (op == 0x34 && data.size() == 1 && data[0] < 6) {
    const auto current = phase.load();
    if (dialog || current == Listening || current == Thinking || current == Speaking) {
      Event("dial_busy");
      cJSON_Delete(json);
      return;
    }
    requested_dial = data[0];
    // telemetry.dial is changed by the UI task only after a successful flush.
  } else if (op == 0x15) {
    report_dirty = true;
    light_dirty = true;
    wifi_dirty = true;
    instrument_dirty = true;
  } else if (op == 0x30) {
    wifi_scan_config_t scan{};
    scan.show_hidden = false;
    if (!scanning.exchange(true) && esp_wifi_scan_start(&scan, false) != ESP_OK) {
      scanning = false;
      Event("wifi_error", "热点扫描暂不可用，请稍后重试");
    }
  } else {
    std::lock_guard<std::mutex> guard(state_mutex);
    if (op == 0x11 && data.size() == 4) {
      lights.mask = ((uint32_t(data[0]) << 24) | (uint32_t(data[1]) << 16) |
                     (uint32_t(data[2]) << 8) | data[3]) &
                    0x77777777;
      lights.flash = lights.dim = 0;
      lights.party = false;
    } else if (op == 0x12 && data.size() == 2 && data[0] < 32 &&
               data[0] % 4 < 3) {
      const auto bit = uint32_t(1) << data[0];
      if (data[1])
        lights.mask |= bit;
      else
        lights.mask &= ~bit;
      lights.party = false;
      lights.flash &= ~(1 << (data[0] / 4));
      lights.dim &= ~(1 << (data[0] / 4));
    } else if (op == 0x14 && data.size() == 1 && data[0] <= 100) {
      lights.brightness = data[0];
      settings_dirty = true;
    } else if (op == 0x16 && data.size() == 2) {
      lights.Group(data[0], data[1]);
      if (data[1] >= 1 && data[1] <= 4) {
        selected_mode = data[1];
        settings_dirty = true;
      }
    } else if (op == 0x17 && data.size() == 1)
      lights.party = data[0] != 0;
    else if (op >= 0x40 &&
             op <= 0x43) { /* No motor output on this test board. */
    }
    light_dirty = true;
    if (op == 0x16) report_dirty = true;
  }
  cJSON_Delete(json);
}
void ControlTask(void *) {
  while (true) {
    Control *job = nullptr;
    if (xQueueReceive(controls, &job, portMAX_DELAY) == pdTRUE) {
      Handle(job->op, job->data, job->epoch);
      delete job;
    }
  }
}
void NetworkTask(void *) {
  int failures = 0;
  spotlight::VoiceRetry retry;
  int64_t next_activation = 0, offline_since = 0, last_ping = 0;
  while (true) {
    if (!wifi_up) {
      const auto until = wifi_trial_until.load();
      if (until && esp_timer_get_time() >= until)
        Enqueue(0xf6, {});
      else if (wifi_retry_at && esp_timer_get_time() >= wifi_retry_at)
        Enqueue(0xf9, {});
      vTaskDelay(pdMS_TO_TICKS(1000));
      continue;
    }
    if (!factory_ready) {
      vTaskDelay(pdMS_TO_TICKS(1000));
      continue;
    }
    if (!activated) {
      if (esp_timer_get_time() < next_activation) {
        vTaskDelay(pdMS_TO_TICKS(1000));
        continue;
      }
      auto credential = identity::Activate(device_id);
      if (credential.empty()) {
        const int delay_seconds =
            std::min(60, 5 * (1 << std::min(failures++, 3)));
        next_activation = esp_timer_get_time() + delay_seconds * 1000000LL;
        Event("activation_pending", "正在重试设备激活");
        continue;
      }
      {
        std::lock_guard<std::mutex> guard(config_mutex);
        token = credential;
        Save("device_token", token);
      }
      activated = true;
      failures = 0;
      reconnect = true;
      offline_since = esp_timer_get_time();
    }
    const auto now = esp_timer_get_time();
    {
      std::lock_guard<std::mutex> guard(voice_mutex);
      if (hello_deadline && now >= hello_deadline)
        FailSocketLocked(socket_epoch.load(), "hello timeout");
    }
    if (ws_up) {
      retry.Ready();
      offline_since = now;
      const uint32_t epoch = socket_epoch.load();
      if (!socket_client || !esp_websocket_client_is_connected(socket_client)) {
        FailSocket(epoch, "transport inactive");
      } else if (now - last_ping > 30000000) {
        SendText("{\"type\":\"ping\"}", epoch);
        last_ping = now;
      }
    } else if (offline_since && now - offline_since > 45000000) {
      activated = false;
      offline_since = 0;
      continue;
    }
    if (retry.Due(now) && (reconnect.exchange(false) || !socket_client)) {
      retry.Attempt(now);
      ESP_LOGI(TAG, "Voice WS connecting");
      std::string url, headers;
      {
        std::lock_guard<std::mutex> guard(config_mutex);
        url = server;
        headers = "Authorization: Bearer " + token +
                  "\r\nDevice-Id: " + device_id + "\r\n";
      }
      url.replace(0, 4, "ws");
      url += "/api/v1/hardware/voice";
      {
        std::lock_guard<std::mutex> guard(voice_mutex);
        socket_events_enabled = false;
        DisconnectVoice();
      }
      std::lock_guard<std::mutex> guard(socket_mutex);
      if (socket_client) {
        // destroy also waits for a running task. A peer close may have
        // already stopped it, so do not call stop on an inactive client.
        esp_websocket_client_destroy(socket_client);
        socket_client = nullptr;
      }
      socket_context = {};
      esp_websocket_client_config_t cfg{};
      cfg.uri = url.c_str();
      cfg.headers = headers.c_str();
      cfg.crt_bundle_attach = esp_crt_bundle_attach;
      // One retry owner for both clean closes and transport errors.
      cfg.disable_auto_reconnect = true;
      cfg.ping_interval_sec = 8;
      cfg.pingpong_timeout_sec = 12;
      cfg.network_timeout_ms = 3000;
      cfg.buffer_size = 2048;
      socket_client = esp_websocket_client_init(&cfg);
      if (socket_client) {
        auto rc = esp_websocket_register_events(socket_client, WEBSOCKET_EVENT_ANY,
                                                 SocketEvent, &socket_context);
        if (rc == ESP_OK) {
          {
            std::lock_guard<std::mutex> guard(voice_mutex);
            socket_events_enabled = true;
          }
          rc = esp_websocket_client_start(socket_client);
        }
        if (rc != ESP_OK) {
          ESP_LOGW(TAG, "Voice WS start failed: %s", esp_err_to_name(rc));
          reconnect = true;
        }
      } else {
        ESP_LOGW(TAG, "Voice WS init failed");
      }
    }
    vTaskDelay(pdMS_TO_TICKS(1000));
  }
}
void CaptureTask(void *) {
  std::vector<int16_t> pcm(kSamples);
  using Gate = spotlight::ConversationGate;
  Gate gate;
  // Preserve the onset of short answers like "two", never across turns.
  constexpr int frames = 8;
  std::vector<int16_t> recent(kSamples * frames);
  int cursor = 0, filled = 0;
  int64_t deadline = 0, waiting_since = 0;
  size_t sent_bytes = 0;
  uint32_t generation = 0, epoch = 0;
  bool recording = false; // Sole owner of audio stream boundaries.
  while (true) {
    if (audio.ReadPcm(pcm.data(), kSamples) != ESP_OK) {
      {
        std::lock_guard<std::mutex> guard(voice_mutex);
        dialog = false;
        talk.Cancel();
        phase = Error;
      }
      recording = false;
      SendText("{\"type\":\"abort\"}", epoch);
      Event("error", "麦克风读取失败，请重新启动设备");
      vTaskDelay(pdMS_TO_TICKS(200));
      continue;
    }
    level = ojoy::MeasureAudio(pcm.data(), pcm.size()).rms;
    const auto now = esp_timer_get_time();
    if (farewell_turn && now >= farewell_until) {
      std::lock_guard<std::mutex> guard(voice_mutex);
      if (farewell_turn && now >= farewell_until) {
        farewell_turn = 0;
        ending = true;
      }
    }
    if (dialog && (phase == Thinking || phase == Speaking)) {
      if (!waiting_since) waiting_since = now;
      if (now - waiting_since >= 90000000) {
        std::lock_guard<std::mutex> guard(voice_mutex);
        if (dialog && (phase == Thinking || phase == Speaking))
          EndDialog(true, false);
      }
    } else {
      waiting_since = 0;
    }
    // Playback sets Idle only after draining the queue and muting the amp.
    if (dialog && phase == Idle && !ending) {
      std::lock_guard<std::mutex> guard(voice_mutex);
      if (dialog && phase == Idle && !ending && ws_up && ai_enabled) {
        talk.Press();
        phase = Listening;
      }
    }
    auto gesture = talk.Get();
    if (spotlight::TalkRequest::Generation(gesture) != generation) {
      generation = spotlight::TalkRequest::Generation(gesture);
      epoch = socket_epoch.load();
      recording = false;
      cursor = filled = 0;
      // An empty recognition is not a follow-up. Keep the original timeout.
      if (!retry_silence.exchange(false)) deadline = now + Gate::kIdleUs;
      gate.Reset(deadline - Gate::kIdleUs);
      if (!spotlight::TalkRequest::Held(gesture) &&
          !spotlight::TalkRequest::Cancelled(gesture)) {
        // A link reset is local only. Never send an end_dialog on a fresh socket.
        if (!ws_up && talk.Get() == gesture) NotifyEvent("cancelled", "", generation);
        continue;
      }
      if (spotlight::TalkRequest::Cancelled(gesture)) {
        if (generation == farewell_turn) {
          char msg[112];
          std::snprintf(msg, sizeof(msg),
              "{\"type\":\"abort\",\"end_dialog\":true,\"goodbye_turn\":%u}",
              unsigned(generation));
          SendText(msg, epoch);
        } else {
          SendText("{\"type\":\"abort\",\"end_dialog\":true}", epoch);
        }
        NotifyEvent("cancelled", "", generation);
      }
      if (spotlight::TalkRequest::Held(gesture)) {
        const bool first_listen = first_turn.exchange(false);
        if (first_listen)
          SendText("{\"type\":\"abort\",\"end_dialog\":true}", epoch, generation);
        idle_seconds = std::max(0, int((deadline - now + 999999) / 1000000));
        NotifyEvent(first_listen ? "listening" : "relistening", "", generation);
        continue; // Never include a pre-entry or playback frame.
      }
    }
    if (!dialog || phase != Listening || !spotlight::TalkRequest::Held(gesture))
      continue;
    const auto event = gate.Feed(now, level.load());
    if (event == Gate::Exit) {
      std::lock_guard<std::mutex> guard(voice_mutex);
      if (dialog && talk.Get() == gesture) EndDialog(true);
      continue;
    }
    if (!recording) {
      idle_seconds = int((deadline - now + 999999) / 1000000);
      std::copy(pcm.begin(), pcm.end(), recent.begin() + cursor * kSamples);
      cursor = (cursor + 1) % frames;
      filled = std::min(frames, filled + 1);
      if (event != Gate::Start || !talk.AcceptsTurn(generation)) continue;
      idle_seconds = 0;
      auto *start = cJSON_CreateObject();
      cJSON_AddStringToObject(start, "type", "listen");
      cJSON_AddStringToObject(start, "state", "start");
      cJSON_AddStringToObject(start, "mode", "manual");
      cJSON_AddNumberToObject(start, "turn", generation);
      cJSON_AddBoolToObject(start, "continuous", true);
      const auto text = Encode(start);
      cJSON_Delete(start);
      if (!SendText(text, epoch, generation)) {
        talk.ReleaseIf(generation);
        VoiceStatus(generation, Error, "error", "语音连接已中断，请稍后重试");
        continue;
      }
      ESP_LOGI(TAG, "Voice start epoch=%u turn=%u", unsigned(epoch), unsigned(generation));
      recording = true;
      sent_bytes = 0;
    }
    if (recording && (event == Gate::Stop || sent_bytes >= 476160)) {
      talk.ReleaseIf(generation);
      recording = false;
      // No audio frame may be sent after stop or cancellation.
      if (!talk.AcceptsTurn(generation) || sent_bytes < 3200) {
        SendText("{\"type\":\"abort\"}", epoch);
        VoiceStatus(generation, Error, "error", "没有听清，请重试");
      } else if (SendText("{\"type\":\"listen\",\"state\":\"stop\"}", epoch,
                          generation)) {
        VoiceStatus(generation, Thinking, "processing", "正在识别");
      } else {
        VoiceStatus(generation, Error, "error", "录音发送失败，请重新说一次");
      }
      ESP_LOGI(TAG, "Voice turn=%u audio_bytes=%u", unsigned(generation),
               unsigned(sent_bytes));
    }
    if (recording) {
      bool failed = false;
      const int count = event == Gate::Start ? filled : 1;
      for (int i = 0; i < count; ++i) {
        const int index = (cursor + frames - filled + i) % frames;
        auto *samples = event == Gate::Start
                            ? recent.data() + index * kSamples : pcm.data();
        std::lock_guard<std::mutex> guard(socket_mutex);
        if (talk.Get() != gesture || !dialog) break;
        constexpr int bytes = kSamples * sizeof(int16_t);
        if (!socket_client || !ws_up || socket_epoch.load() != epoch ||
            !esp_websocket_client_is_connected(socket_client) ||
            esp_websocket_client_send_bin(socket_client,
                reinterpret_cast<const char *>(samples), bytes,
                pdMS_TO_TICKS(200)) != bytes) {
          failed = true;
          break;
        }
        sent_bytes += bytes;
      }
      if (failed) {
        FailSocket(epoch, "audio write");
        talk.ReleaseIf(generation);
        recording = false;
        VoiceStatus(generation, Error, "error",
                    "录音上传中断，请检查网络后重试");
      }
    }
  }
}
void PlaybackTask(void *) {
  Pcm pcm{};

  while (true) {
    const int target = audio.volume.load();
    if (applied_volume != target && audio.ApplyVolume() == ESP_OK &&
        target == audio.volume.load()) {
      applied_volume = target;
      instrument_dirty = true;
    }
    if (xQueueReceive(playback, &pcm, pdMS_TO_TICKS(30)) == pdTRUE &&
        phase == Speaking) {
      gpio_set_level(ojoy::kAmp, 1);
      const auto turn = spotlight::TalkRequest::Generation(talk.Get());
      if (audio.WritePcm(pcm.samples, pcm.bytes / 2) != ESP_OK && talk.AcceptsTurn(turn)) {
        ending = true;
        VoiceStatus(turn, Error, "error", "语音播放中断，请重试");
      }
    }
    if (ending && uxQueueMessagesWaiting(playback) == 0) {
      const auto turn = spotlight::TalkRequest::Generation(talk.Get());
      vTaskDelay(pdMS_TO_TICKS(100));
      bool done = false;
      {
        std::lock_guard<std::mutex> guard(voice_mutex);
        if (!ending || turn != spotlight::TalkRequest::Generation(talk.Get()) ||
            uxQueueMessagesWaiting(playback) != 0) continue;
        gpio_set_level(ojoy::kAmp, 0);
        if (phase == Speaking) {
          phase = Idle;
          done = talk.AcceptsTurn(turn);
        }
        ending = false;
      }
      if (done) NotifyEvent("finished", "", turn);
    }
  }
}
Instrument ReadInstrument() {
  std::lock_guard<std::mutex> guard(instrument_mutex);
  return instrument;
}
bool SaveReference(spotlight::Gravity v) {
  nvs_handle_t nvs;
  if (nvs_open("spotlight", NVS_READWRITE, &nvs) != ESP_OK)
    return false;
  const bool ok = nvs_set_blob(nvs, "imu_zero_v1", &v, sizeof(v)) == ESP_OK &&
                  nvs_commit(nvs) == ESP_OK;
  nvs_close(nvs);
  return ok;
}
void InstrumentTask(void *) {
  spotlight::Attitude filter;
  Instrument next;
  int64_t settle_until = 0;
  nvs_handle_t nvs;
  if (nvs_open("spotlight", NVS_READONLY, &nvs) == ESP_OK) {
    spotlight::Gravity zero;
    size_t size = sizeof(zero);
    if (nvs_get_blob(nvs, "imu_zero_v1", &zero, &size) == ESP_OK &&
        size == sizeof(zero) && zero.Unit()) {
      filter.Restore(zero);
      next.calibrated = true;
      ESP_LOGI(TAG, "Level reference restored");
    }
    nvs_close(nvs);
  }
  while (true) {
    const uint32_t id = level_request.load();
    if (id && !settle_until) {
      // Let a tap on the screen settle before taking the 32 measurements.
      settle_until = esp_timer_get_time() + 350000;
      ++next.operation;
      next.request = id;
    }
    const bool settling = id && esp_timer_get_time() < settle_until;
    if (id && !settling && filter.status != spotlight::LevelStatus::Sampling)
      filter.Begin();
    uint8_t data[12]{};
    if (devices.imu_ok() &&
        devices.Read(devices.imu_address(), 0x35, data, 12)) {
      const auto vector = [&](int i, float scale) {
        return spotlight::Gravity{ojoy::SignedLe16(data + i) / scale,
                                  ojoy::SignedLe16(data + i + 2) / scale,
                                  ojoy::SignedLe16(data + i + 4) / scale};
      };
      next.pose =
          filter.Sample(vector(0, 4096.f), vector(6, 64.f), SaveReference);
    } else {
      filter.Missing();
      next.pose = {};
    }
    const auto status = settling ? spotlight::LevelStatus::Sampling : filter.status;
    const bool changed = next.status != status;
    next.status = status;
    if (status == spotlight::LevelStatus::Saved) next.calibrated = true;
    {
      std::lock_guard<std::mutex> guard(instrument_mutex);
      instrument = next;
    }
    if (id && next.status != spotlight::LevelStatus::Sampling) {
      ESP_LOGI(TAG, "Level %s", spotlight::LevelName(next.status));
      settle_until = 0;
      level_request = 0;
    }
    if (changed)
      instrument_dirty = true;
    vTaskDelay(pdMS_TO_TICKS(25));
  }
}
// Pose changes more frequently than Wi-Fi, authentication and lighting.
void AddPose(cJSON *out, const spotlight::Pose &pose) {
  cJSON_AddBoolToObject(out, "imu", pose.valid);
  if (!pose.valid) return;
  // Use the exact decimal visible on the display, not float conversion noise.
  char number[16];
  std::snprintf(number, sizeof(number), "%.1f", double(pose.roll));
  cJSON_AddRawToObject(out, "roll", number);
  std::snprintf(number, sizeof(number), "%.1f", double(pose.pitch));
  cJSON_AddRawToObject(out, "pitch", number);
}
void ReportInstrument() {
  if (!OJoyBle::Connected())
    return;
  auto value = ReadInstrument();
  auto *out = cJSON_CreateObject();
  AddPose(out, value.pose);
  cJSON_AddBoolToObject(out, "cal", value.calibrated);
  cJSON_AddNumberToObject(out, "seq", value.operation);
  cJSON_AddBoolToObject(out, "prefs", settings_ok.load());
  cJSON_AddNumberToObject(out, "req", value.request);
  cJSON_AddStringToObject(out, "level", spotlight::LevelName(value.status));
  if (applied_screen >= 5)
    cJSON_AddNumberToObject(out, "scr", applied_screen);
  if (applied_volume >= 0)
    cJSON_AddNumberToObject(out, "vol", applied_volume);
  BleJson(0x24, out);
}
void ReportLights() {
  spotlight::LightState snapshot;
  {
    std::lock_guard<std::mutex> guard(state_mutex);
    snapshot = lights;
  }
  OJoyBle::Send(0x20, {uint8_t(snapshot.party), snapshot.flash, snapshot.dim,
                       snapshot.brightness, 21, uint8_t(snapshot.mask >> 24),
                       uint8_t(snapshot.mask >> 16),
                       uint8_t(snapshot.mask >> 8), uint8_t(snapshot.mask), 3});
}
void Report() {
  auto *telemetry = cJSON_CreateObject();
  cJSON_AddStringToObject(telemetry, "did", device_id.c_str());
  cJSON_AddStringToObject(telemetry, "kfw", "ojoy-touch-0.5.6");
  if (displayed_dial >= 0)
    cJSON_AddNumberToObject(telemetry, "dial", displayed_dial);
  cJSON_AddBoolToObject(telemetry, "flk", false);
  cJSON_AddNumberToObject(telemetry, "caps", 1);
  cJSON_AddBoolToObject(telemetry, "test", true);
  cJSON_AddNumberToObject(telemetry, "sync", 2);
  cJSON_AddNumberToObject(telemetry, "voice_phase", int(phase.load()));
  cJSON_AddNumberToObject(telemetry, "turn", spotlight::TalkRequest::Generation(talk.Get()));
  cJSON_AddNumberToObject(telemetry, "mode", selected_mode);
  cJSON_AddNumberToObject(telemetry, "instrument", 1);
  cJSON_AddBoolToObject(telemetry, "voice_online", ws_up && phase != Offline && ai_enabled);
  cJSON_AddBoolToObject(telemetry, "ai_enabled", ai_enabled);
  cJSON_AddNumberToObject(telemetry, "auth_version", 1);
  cJSON_AddBoolToObject(telemetry, "activated", activated);
  cJSON_AddBoolToObject(telemetry, "local_authorized", local_authorized);
  cJSON_AddBoolToObject(telemetry, "pairing_open",
                        esp_timer_get_time() < pairing_until);
  const char *setup = !factory_ready ? "设备未出厂登记，请联系售后"
                      : !wifi_up     ? "请选择 Wi-Fi 并输入密码"
                      : !activated   ? "网络已连接，正在激活设备"
                      : !ws_up       ? "设备已激活，正在连接语音服务"
                                     : "设备在线，等待手机验证绑定";
  cJSON_AddStringToObject(telemetry, "setup_message", setup);
  {
    std::lock_guard<std::mutex> guard(config_mutex);
    cJSON_AddStringToObject(telemetry, "ble_nonce", ble_nonce.c_str());
    cJSON_AddBoolToObject(telemetry, "bound", !owner_id.empty());
  }
  AddPose(telemetry, ReadInstrument().pose);
  uint8_t soc[2]{};
  if (devices.Read(ojoy::kGaugeAddress, 0x2c, soc, 2) && soc[1] == 0 &&
      soc[0] <= 100) {
    battery = soc[0];
    cJSON_AddNumberToObject(telemetry, "bat", soc[0]);
  } else {
    battery = -1;
    cJSON_AddNullToObject(telemetry, "bat");
  }
  // BQ27220 Current() is signed. External power with zero net current
  // does not count as charging the battery.
  uint8_t current[2]{};
  charging = battery >= 0 && devices.Read(ojoy::kGaugeAddress, 0x0c, current, 2) &&
             ojoy::SignedLe16(current) > 0;
  cJSON_AddBoolToObject(telemetry, "chg", charging);
  BleJson(0x21, telemetry);
}
void ReportWifi() {
  auto *wifi = cJSON_CreateObject();
  if (wifi_up && station) {
    esp_netif_ip_info_t addr{};
    wifi_ap_record_t ap{};
    if (esp_netif_get_ip_info(station, &addr) == ESP_OK &&
        esp_wifi_sta_get_ap_info(&ap) == ESP_OK) {
      char ip[20];
      std::snprintf(ip, sizeof(ip), IPSTR, IP2STR(&addr.ip));
      cJSON_AddStringToObject(wifi, "ip", ip);
      cJSON_AddNumberToObject(wifi, "r", ap.rssi);
    }
  }
  cJSON_AddNumberToObject(wifi, "st", wifi_state);
  {
    std::lock_guard<std::mutex> guard(config_mutex);
    cJSON_AddStringToObject(wifi, "s", ssid.c_str());
  }
  BleJson(0x33, wifi);
}
void ReportTask(void *) {
  int64_t pose_due = 0, full_due = 0, light_due = 0, wifi_due = 0;
  int64_t earliest_light = 0, earliest_pose = 0;
  bool was_connected = false;
  while (true) {
    const int64_t now = esp_timer_get_time();
    const bool connected = OJoyBle::Connected();
    if (connected && !was_connected)
      pose_due = full_due = light_due = wifi_due = 0;
    was_connected = connected;
    if (connected && now >= earliest_light &&
        (light_dirty.exchange(false) || now >= light_due)) {
      ReportLights();
      earliest_light = now + 100000;
      light_due = now + 2000000;
    }
    if (connected && now >= earliest_pose &&
        (instrument_dirty.exchange(false) || now >= pose_due)) {
      ReportInstrument();
      earliest_pose = now + 90000;
      pose_due = now + 200000;
    }
    // Continue reading battery even without a phone. Large identity packets
    // are independent of slider movements and frequent pose reports.
    if (report_dirty.exchange(false) || now >= full_due) {
      Report();
      full_due = now + (local_authorized ? 4000000 : 1500000);
    }
    if (connected && (wifi_dirty.exchange(false) || now >= wifi_due)) {
      ReportWifi();
      wifi_due = now + 5000000;
    }
    vTaskDelay(pdMS_TO_TICKS(40));
  }
}
void TouchAction(spotlight::UiAction action, int value) {
  using A = spotlight::UiAction;
  if (action == A::VoiceStart)
    StartDialog();
  else if (action == A::CancelVoice) {
    std::lock_guard<std::mutex> guard(voice_mutex);
    if (dialog) EndDialog(false);
  } else if (action == A::Dial) {
    requested_dial = std::clamp(value, 0, 5);
    settings_dirty = true;
  } else if (action == A::AllowPairing)
    Enqueue(0xf3, {});
  else if (action == A::Calibrate)
    RequestLevel(kLocalLevel);
  else if (action == A::Volume) {
    audio.SetVolume(std::clamp(value, 0, 100));
    settings_dirty = true;
  } else if (action == A::Backlight) {
    display_light = std::clamp(value, 5, 100);
    settings_dirty = true;
  } else {
    std::lock_guard<std::mutex> guard(state_mutex);
    if (action == A::Brightness) {
      if (lights.party) return;
      lights.brightness = std::clamp(value, 0, 100);
      settings_dirty = true;
    } else if (action == A::Party) {
      lights.party = !lights.party;
    } else if (action == A::Batch) {
      lights.Group((value >> 8) & 255, value & 255);
    } else if (action == A::Channel && value >= 0 && value < 32 && value % 4 < 3) {
      lights.ToggleChannel(value);
    } else if (action == A::Mode) {
      selected_mode = value;
      uint8_t on = 0;
      for (int i = 0; i < 8; ++i)
        if ((lights.mask >> (i * 4)) & 7)
          on |= 1 << i;
      lights.Group(on, value);
      settings_dirty = true;
    } else if (action == A::GroupToggle && value >= 0 && value < 8) {
      lights.Toggle(value, selected_mode.load());
    }
    light_dirty = true;
    if (action == A::Mode) report_dirty = true;
  }
}
} // namespace

extern "C" void app_main() {
  ESP_ERROR_CHECK(nvs_flash_init());
  auto *saved_ai = cJSON_Parse(Load("ai_config").c_str());
  if (saved_ai) {
    auto *enabled = cJSON_GetObjectItem(saved_ai, "enabled");
    if (cJSON_IsBool(enabled))
      ai_enabled = cJSON_IsTrue(enabled);
    cJSON_Delete(saved_ai);
  }
  ssid = Load("ssid");
  password = Load("password");
  server = identity::kServer;
  owner_id = Load("owner");
  requested_dial = std::clamp(std::atoi(Load("dial", "0").c_str()), 0, 5);
  display_light =
      std::clamp(std::atoi(Load("backlight", "80").c_str()), 5, 100);
  selected_mode = std::clamp(std::atoi(Load("mode", "1").c_str()), 1, 4);
  lights.brightness = std::clamp(std::atoi(Load("white", "100").c_str()), 0, 100);
  audio.SetVolume(std::clamp(std::atoi(Load("volume", "45").c_str()), 0, 100));
  uint8_t mac[6];
  ESP_ERROR_CHECK(esp_read_mac(mac, ESP_MAC_WIFI_STA));
  char id[18];
  std::snprintf(id, sizeof(id), "%02x:%02x:%02x:%02x:%02x:%02x", mac[0], mac[1],
                mac[2], mac[3], mac[4], mac[5]);
  device_id = id;
  factory_ready = identity::Init(device_id);
  ble_nonce = identity::Random(32);
  if (owner_id.empty())
    pairing_until = esp_timer_get_time() + 300000000;
  gpio_set_direction(ojoy::kAmp, GPIO_MODE_OUTPUT);
  gpio_set_level(ojoy::kAmp, 0);
  ESP_ERROR_CHECK(devices.Init());
  ESP_ERROR_CHECK(screen.Init());
  ESP_ERROR_CHECK(audio.Init(devices.main_bus()));
  controls = xQueueCreate(24, sizeof(Control *));
  // Task-to-task PCM copies only. Keep the 65,600-byte payload out of
  // internal RAM needed by the radio controllers and DMA descriptors.
  playback = xQueueCreateWithCaps(32, sizeof(Pcm),
                                  MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
  if (!controls || !playback)
    ESP_ERROR_CHECK(ESP_ERR_NO_MEM);
  ESP_ERROR_CHECK(esp_netif_init());
  ESP_ERROR_CHECK(esp_event_loop_create_default());
  station = esp_netif_create_default_wifi_sta();
  wifi_init_config_t wifi = WIFI_INIT_CONFIG_DEFAULT();
  ESP_ERROR_CHECK(esp_wifi_init(&wifi));
  ESP_ERROR_CHECK(esp_event_handler_register(WIFI_EVENT, ESP_EVENT_ANY_ID,
                                             WifiEvent, nullptr));
  ESP_ERROR_CHECK(esp_event_handler_register(IP_EVENT, IP_EVENT_STA_GOT_IP,
                                             WifiEvent, nullptr));
  ESP_ERROR_CHECK(esp_wifi_set_storage(WIFI_STORAGE_RAM));
  ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_STA));
  ESP_ERROR_CHECK(esp_wifi_start());
  OJoyBle::Start(Enqueue);
  if (!ssid.empty())
    WifiConfig();
  auto task = [](TaskFunction_t fn, const char *label, uint32_t stack,
                 UBaseType_t priority) {
    if (xTaskCreatePinnedToCore(fn, label, stack, nullptr, priority, nullptr,
                                0) != pdPASS)
      ESP_ERROR_CHECK(ESP_ERR_NO_MEM);
  };
  task(ControlTask, "control", 8192, 4);
  task(NetworkTask, "network", 10240, 3);
  task(CaptureTask, "capture", 8192, 5);
  task(PlaybackTask, "playback", 4096, 5);
  task(InstrumentTask, "attitude", 6144, 3);
  task(ReportTask, "telemetry", 8192, 3);
  ESP_ERROR_CHECK(spotlight::InitUiPort(screen, devices)
                      ? ESP_OK
                      : ESP_ERR_NO_MEM);
  spotlight::ProductUi ui;
  ui.Init(TouchAction);

  int64_t settings_due = 0, dial_retry = 0;
  ESP_LOGI(TAG, "OJoy 0.5.6 imu=%d display=%d volume=%d", devices.imu_ok(),
           display_light.load(), audio.volume.load());
  ESP_LOGI(TAG, "Internal free=%u largest=%u, PSRAM free=%u",
           unsigned(heap_caps_get_free_size(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT)),
           unsigned(heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT)),
           unsigned(heap_caps_get_free_size(MALLOC_CAP_SPIRAM)));
  ESP_LOGI(TAG, "Touch UI ready for %s; no physical lamp or motor outputs",
           device_id.c_str());
  ESP_LOGI(TAG, "UI core=%d; touch/audio/network tasks pinned to core 0",
           xPortGetCoreID());
  while (true) {
    const auto now = esp_timer_get_time();
    spotlight::UiState view;
    if (return_home.exchange(false) && ui.page() == spotlight::UiPage::Voice)
      ui.Open(spotlight::UiPage::Home);
    view.dialog = dialog;
    view.idle_seconds = idle_seconds;
    view.phase = phase.load();
    view.mic = level;
    view.battery = battery;
    view.charging = charging;
    view.ai_enabled = ai_enabled;
    view.authorized = local_authorized;
    view.dial = requested_dial;
    view.volume = audio.volume;
    view.backlight = display_light;
    const auto meter = ReadInstrument();
    view.pose_valid = meter.pose.valid;
    view.roll = meter.pose.roll;
    view.pitch = meter.pose.pitch;
    view.level_status = meter.status;
    view.has_reference = meter.calibrated;
    view.settings_ok = settings_ok;

    view.color = selected_mode;
    view.wifi = wifi_up;
    view.ble = OJoyBle::Connected();
    view.activated = activated;
    view.factory_ready = factory_ready;
    view.voice = ws_up && phase != Offline && ai_enabled;
    view.pairing = now < pairing_until;
    {
      std::lock_guard<std::mutex> guard(state_mutex);
      view.mask = lights.mask;
      view.brightness = lights.brightness;
      view.flash = lights.flash;
      view.dim = lights.dim;
      view.party = lights.party;
    }
    {
      std::lock_guard<std::mutex> guard(ui_mutex);
      view.transcript = transcript;
      view.reply = reply;
      view.error = ui_error;
      view.processing = processing;
    }
    if (view.dial != displayed_dial && now >= dial_retry) {
      if (ui.page() == spotlight::UiPage::Voice && view.phase >= Listening &&
          view.phase <= Speaking && displayed_dial >= 0) {
        requested_dial = displayed_dial.load();
        view.dial = displayed_dial;
        Enqueue(0xf7, {});
      } else {
        ui.Open(spotlight::UiPage::Home);
      }
    }
    ui.Update(view);
    spotlight::UiTick();
    if (view.dial != displayed_dial && now >= dial_retry &&
        ui.built_dial() == view.dial &&
        ui.built_page() == spotlight::UiPage::Home) {
      if (spotlight::RefreshUiNow()) {
        displayed_dial = view.dial;
        settings_dirty = true;
        report_dirty = true;
        ESP_LOGI(TAG, "Dial displayed: %d", view.dial);
      } else {
        Event("error", "屏幕更新失败，表盘尚未应用");
        dial_retry = now + 2000000;
      }
    }
    const int target = display_light.load();
    if (applied_screen != target &&
        screen.Brightness(target * 255 / 100) == ESP_OK) {
      applied_screen = target;
      instrument_dirty = true;
    }
    if (settings_dirty.exchange(false))
      settings_due = now + 1000000;
    if (settings_due && now >= settings_due) {
      const bool ok = SaveUiSettings();
      if (settings_ok.exchange(ok) != ok)
        instrument_dirty = true;
      settings_due = 0;
    }
    vTaskDelay(pdMS_TO_TICKS(2));
  }
}
