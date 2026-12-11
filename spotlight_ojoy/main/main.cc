#include "ble_uart.h"
#include "cJSON.h"
#include "esp_crt_bundle.h"
#include "esp_event.h"
#include "esp_log.h"
#include "esp_mac.h"
#include "esp_netif.h"
#include "esp_timer.h"
#include "esp_websocket_client.h"
#include "esp_wifi.h"
#include "esp_wn_iface.h"
#include "esp_wn_models.h"
#include "freertos/queue.h"
#include "hardware.h"
#include "identity.h"
#include "light_state.h"
#include "model_path.h"
#include "nvs.h"
#include "nvs_flash.h"
#include <algorithm>
#include <atomic>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

namespace {
constexpr char TAG[] = "SPOTLIGHT";
constexpr int kSamples = 480;
enum Phase { Offline, Idle, Listening, Thinking, Speaking, Error };
std::atomic<Phase> phase{Offline};
std::atomic<bool> wifi_up{false}, ws_up{false}, recording{false}, ending{false};
std::atomic<bool> reconnect{true}, report_dirty{true};
std::atomic<int> level{0};
std::atomic<int> wifi_state{0};
std::atomic<int> turn_id{0};
std::atomic<bool> ai_enabled{true};
std::atomic<bool> activated{false}, factory_ready{false},
    local_authorized{false};
std::atomic<int64_t> pairing_until{0};
ojoy::Devices devices;
ojoy::Screen screen;
ojoy::Audio audio;
spotlight::LightState lights;
std::mutex state_mutex, socket_mutex, config_mutex;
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
bool SendText(const std::string &text) {
  std::lock_guard<std::mutex> guard(socket_mutex);
  return socket_client && ws_up &&
         esp_websocket_client_send_text(socket_client, text.data(), text.size(),
                                        pdMS_TO_TICKS(500)) >= 0;
}
void SendJson(cJSON *json) {
  SendText(Encode(json));
  cJSON_Delete(json);
}
void BleJson(uint8_t op, cJSON *json) {
  auto text = Encode(json);
  cJSON_Delete(json);
  OJoyBle::Send(op, {text.begin(), text.end()});
}
void Event(const char *event, const std::string &text = "") {
  auto *json = cJSON_CreateObject();
  cJSON_AddStringToObject(json, "event", event);
  cJSON_AddStringToObject(json, "text", text.c_str());
  BleJson(0x3b, json);
}
void Save(const char *key, const std::string &value) {
  nvs_handle_t nvs;
  if (nvs_open("spotlight", NVS_READWRITE, &nvs) == ESP_OK) {
    nvs_set_str(nvs, key, value.c_str());
    nvs_commit(nvs);
    nvs_close(nvs);
  }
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
cJSON *Snapshot() {
  std::lock_guard<std::mutex> guard(state_mutex);
  auto *json = cJSON_CreateObject();
  cJSON_AddNumberToObject(json, "brightness", lights.brightness);
  cJSON_AddNumberToObject(json, "ch_mask", lights.mask);
  cJSON_AddBoolToObject(json, "has_camp_module", false);
  cJSON_AddBoolToObject(json, "test_board", true);
  cJSON_AddBoolToObject(json, "front_linked", false);
  return json;
}
bool Apply(cJSON *array) {
  if (!cJSON_IsArray(array) || cJSON_GetArraySize(array) > 16)
    return false;
  std::lock_guard<std::mutex> guard(state_mutex);
  auto next = lights;
  cJSON *action = nullptr;
  cJSON_ArrayForEach(action, array) {
    const std::string kind = String(action, "type");
    if (kind == "group_set") {
      const int groups = Number(action, "groups", -1),
                act = Number(action, "act", -1);
      if (groups < 0 || groups > 255 || act < 0 || act > 5)
        return false;
      next.Group(groups, act);
    } else if (kind == "brightness") {
      int duty = Number(action, "duty", -1);
      if (duty < 0 || duty > 100)
        return false;
      next.brightness = duty;
    } else if (kind == "all_off") {
      next.Group(255, 0);
    } else if (kind == "party") {
      next.party = cJSON_IsTrue(cJSON_GetObjectItem(action, "on"));
    } else
      return false; // Never execute motor/unknown actions by voice.
  }
  lights = next;
  report_dirty = true;
  return true;
}
void StopRecording() {
  if (recording.exchange(false)) {
    SendText("{\"type\":\"listen\",\"state\":\"stop\"}");
    phase = Thinking;
  }
}
void StartRecording(bool manual) {
  if (!ai_enabled) {
    Event("error", "AI语音已关闭，请在App中启用");
    return;
  }
  if (!ws_up || phase == Offline) {
    Event("error", "服务器未连接，请先在App保存Wi-Fi及服务器配置");
    return;
  }
  recording = false;
  if (phase == Speaking || phase == Thinking)
    SendText("{\"type\":\"abort\"}");
  xQueueReset(playback);
  ending = false;
  gpio_set_level(ojoy::kAmp, 0);
  auto *start = cJSON_CreateObject();
  cJSON_AddStringToObject(start, "type", "listen");
  cJSON_AddStringToObject(start, "state", "start");
  cJSON_AddStringToObject(start, "mode", manual ? "manual" : "auto");
  cJSON_AddNumberToObject(start, "turn", ++turn_id);
  SendJson(start);
  phase = Listening;
  recording = true;
}
void WifiConfig() {
  wifi_config_t cfg{};
  {
    std::lock_guard<std::mutex> guard(config_mutex);
    std::strncpy(reinterpret_cast<char *>(cfg.sta.ssid), ssid.c_str(),
                 sizeof(cfg.sta.ssid) - 1);
    std::strncpy(reinterpret_cast<char *>(cfg.sta.password), password.c_str(),
                 sizeof(cfg.sta.password) - 1);
  }
  esp_wifi_disconnect();
  wifi_state = 1;
  esp_wifi_set_config(WIFI_IF_STA, &cfg);
  esp_wifi_connect();
}
void WifiEvent(void *, esp_event_base_t base, int32_t id, void *data) {
  if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) {
    wifi_up = true;
    wifi_state = 2;
    reconnect = true;
  } else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_DISCONNECTED) {
    wifi_up = false;
    const auto reason =
        static_cast<wifi_event_sta_disconnected_t *>(data)->reason;
    wifi_state = (reason == WIFI_REASON_AUTH_FAIL ||
                  reason == WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT ||
                  reason == WIFI_REASON_HANDSHAKE_TIMEOUT)
                     ? 3
                     : 0;
    ws_up = false;
    recording = false;
    phase = Offline;
  }
}
void Enqueue(uint8_t op, std::vector<uint8_t> data) {
  auto *job = new Control{op, std::move(data)};
  if (xQueueSend(controls, &job, 0) != pdTRUE)
    delete job;
}
void SocketEvent(void *, esp_event_base_t, int32_t id, void *event) {
  auto *data = static_cast<esp_websocket_event_data_t *>(event);
  if (id == WEBSOCKET_EVENT_CONNECTED) {
    // Connection task sends hello after this flag; server hello enables
    // recording.
    Enqueue(0xf1, {});
  } else if (id == WEBSOCKET_EVENT_DISCONNECTED ||
             id == WEBSOCKET_EVENT_ERROR) {
    ws_up = false;
    recording = false;
    phase = Offline;
    ending = true;
  } else if (id == WEBSOCKET_EVENT_DATA) {
    static std::vector<uint8_t> fragment;
    static int opcode = 0;
    if (data->op_code == 8 || data->op_code == 9 || data->op_code == 10)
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
      Enqueue(0xf0, std::move(fragment));
    else if (opcode == 2 && fragment.size() <= 2048 &&
             fragment.size() % 2 == 0 && phase == Speaking) {
      Pcm pcm{};
      pcm.bytes = fragment.size();
      std::memcpy(pcm.samples, fragment.data(), pcm.bytes);
      if (xQueueSend(playback, &pcm, pdMS_TO_TICKS(100)) != pdTRUE) {
        phase = Error;
        ending = true;
      }
    }
  }
}
void Handle(uint8_t op, const std::vector<uint8_t> &data) {
  if (op == 0xf2) {
    std::lock_guard<std::mutex> guard(config_mutex);
    local_authorized = false;
    ble_nonce = identity::Random(32);
    pending_id.clear();
    report_dirty = true;
    return;
  }
  if (op == 0xf3) {
    pairing_until = esp_timer_get_time() + 120000000;
    Event("pairing_open", "已允许新手机绑定，2 分钟内有效");
    return;
  }
  if (op == 0xf1) {
    // ws_up permits sending but phase stays Offline until server confirms
    // format.
    ws_up = true;
    SendText("{\"type\":\"hello\",\"version\":1,\"audio_params\":{\"format\":"
             "\"pcm\",\"sample_rate\":16000,\"channels\":1}}");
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
        owner_id = client;
        Save("owner", owner_id);
        local_authorized = true;
        pairing_until = 0;
        pending_id.clear();
        Event("bound");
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
      // A fresh nonce is generated for every BLE connection.
      Event("local_ready");
    } else
      Event("pairing_required");
    cJSON_Delete(json);
    return;
  }
  if (op < 0xf0 && op != 0x15 && op != 0x30 && !local_authorized &&
      esp_timer_get_time() >= pairing_until) {
    Event("pairing_required");
    cJSON_Delete(json);
    return;
  }
  if (op == 0xf0 && json) {
    const auto kind = String(json, "type");
    if ((kind == "stt" || kind == "tts" || kind == "recording_stop" ||
         kind == "alert") &&
        Number(json, "turn", -1) != turn_id) {
      cJSON_Delete(json);
      return;
    }
    if (kind == "hello") {
      phase = Idle;
      Event("connected");
    } else if (kind == "recording_stop") {
      recording = false;
      phase = Thinking;
    } else if (kind == "stt") {
      recording = false;
      phase = Thinking;
      Event("stt", String(json, "text"));
    } else if (kind == "tts") {
      const auto state = String(json, "state");
      if (state == "start") {
        recording = false;
        ending = false;
        xQueueReset(playback);
        phase = Speaking;
      } else if (state == "stop") {
        recording = false;
        ending = true;
        if (phase != Speaking)
          phase = Idle;
      } else if (state == "sentence_start")
        Event("reply", String(json, "text"));
    } else if (kind == "get_state" || kind == "apply") {
      bool okay =
          kind == "get_state" || Apply(cJSON_GetObjectItem(json, "actions"));
      auto *ack = cJSON_CreateObject();
      cJSON_AddStringToObject(ack, "type", "ack");
      cJSON_AddNumberToObject(ack, "id", Number(json, "id"));
      cJSON_AddBoolToObject(ack, "ok", okay);
      cJSON_AddItemToObject(ack, "state", Snapshot());
      SendJson(ack);
    } else if (kind == "alert")
      Event("error", String(json, "message"));
  } else if (op == 0x3a) {
    Event("error", "服务入口由产品固件管理，无需填写口令");
  } else if (op == 0x32 && json) {
    const auto network = String(json, "ssid"), key = String(json, "pwd");
    if (!network.empty() && network.size() <= 32 && key.size() <= 63) {
      {
        std::lock_guard<std::mutex> guard(config_mutex);
        ssid = network;
        password = key;
        Save("ssid", ssid);
        Save("password", password);
      }
      WifiConfig();
    }
  } else if (op == 0x39 && json) {
    // App writes the same config to the shared cloud device ID.
    Save("ai_config", Encode(json));
    ai_enabled = cJSON_IsTrue(cJSON_GetObjectItem(json, "enabled"));
    if (!ai_enabled) {
      recording = false;
      SendText("{\"type\":\"abort\"}");
      xQueueReset(playback);
      ending = true;
    }
    Event("ai_saved");
  } else if (op == 0x15)
    report_dirty = true;
  else if (op == 0x30) {
    wifi_scan_config_t scan{};
    scan.show_hidden = false;
    if (esp_wifi_scan_start(&scan, true) == ESP_OK) {
      uint16_t count = 12;
      wifi_ap_record_t results[12]{};
      esp_wifi_scan_get_ap_records(&count, results);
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
    }
  } else {
    std::lock_guard<std::mutex> guard(state_mutex);
    if (op == 0x11 && data.size() == 4) {
      lights.mask = ((uint32_t(data[0]) << 24) | (uint32_t(data[1]) << 16) |
                     (uint32_t(data[2]) << 8) | data[3]) &
                    0x77777777;
      lights.flash = lights.dim = 0;
    } else if (op == 0x12 && data.size() == 2 && data[0] < 32 &&
               data[0] % 4 < 3) {
      const auto bit = uint32_t(1) << data[0];
      if (data[1])
        lights.mask |= bit;
      else
        lights.mask &= ~bit;
      lights.flash &= ~(1 << (data[0] / 4));
      lights.dim &= ~(1 << (data[0] / 4));
    } else if (op == 0x14 && data.size() == 1 && data[0] <= 100)
      lights.brightness = data[0];
    else if (op == 0x16 && data.size() == 2)
      lights.Group(data[0], data[1]);
    else if (op == 0x17 && data.size() == 1)
      lights.party = data[0] != 0;
    else if (op >= 0x40 &&
             op <= 0x43) { /* No motor output on this test board. */
    }
    report_dirty = true;
  }
  cJSON_Delete(json);
}
void ControlTask(void *) {
  while (true) {
    Control *job = nullptr;
    if (xQueueReceive(controls, &job, portMAX_DELAY) == pdTRUE) {
      Handle(job->op, job->data);
      delete job;
    }
  }
}
void NetworkTask(void *) {
  int retry = 0;
  int failures = 0;
  int64_t next_activation = 0, offline_since = 0, last_ping = 0;
  while (true) {
    if (!wifi_up) {
      if (++retry % 5 == 0)
        esp_wifi_connect();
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
    if (ws_up) {
      offline_since = esp_timer_get_time();
      if (offline_since - last_ping > 30000000) {
        SendText("{\"type\":\"ping\"}");
        last_ping = offline_since;
      }
    } else if (offline_since &&
               esp_timer_get_time() - offline_since > 45000000) {
      activated = false;
      offline_since = 0;
      continue;
    }
    if (reconnect.exchange(false) || !socket_client) {
      std::string url, headers;
      {
        std::lock_guard<std::mutex> guard(config_mutex);
        url = server;
        headers = "Authorization: Bearer " + token +
                  "\r\nDevice-Id: " + device_id + "\r\n";
      }
      url.replace(0, 4, "ws");
      url += "/api/v1/hardware/voice";
      std::lock_guard<std::mutex> guard(socket_mutex);
      if (socket_client) {
        esp_websocket_client_stop(socket_client);
        esp_websocket_client_destroy(socket_client);
        socket_client = nullptr;
      }
      ws_up = false;
      esp_websocket_client_config_t cfg{};
      cfg.uri = url.c_str();
      cfg.headers = headers.c_str();
      cfg.crt_bundle_attach = esp_crt_bundle_attach;
      cfg.reconnect_timeout_ms = 3000;
      cfg.network_timeout_ms = 3000;
      cfg.buffer_size = 2048;
      socket_client = esp_websocket_client_init(&cfg);
      if (socket_client) {
        esp_websocket_register_events(socket_client, WEBSOCKET_EVENT_ANY,
                                      SocketEvent, nullptr);
        esp_websocket_client_start(socket_client);
      }
    }
    vTaskDelay(pdMS_TO_TICKS(1000));
  }
}
void CaptureTask(void *) {
  auto *models = esp_srmodel_init("model");
  const char *name =
      models ? esp_srmodel_filter(models, ESP_WN_PREFIX, nullptr) : nullptr;
  auto *wn = name ? esp_wn_handle_from_name(name) : nullptr;
  auto *wake = wn ? wn->create(name, DET_MODE_95) : nullptr;
  const int count = wake ? wn->get_samp_chunksize(wake) : kSamples;
  if (count <= 0 || count > 4096) {
    ESP_LOGE(TAG, "Invalid wake model chunk size");
    vTaskDelete(nullptr);
  }
  std::vector<int16_t> pcm(count);
  ESP_LOGI(TAG, "Wake model: %s; release button to stop manual recording",
           name ? name : "unavailable - use button");
  int64_t started = 0;
  while (true) {
    if (audio.ReadPcm(pcm.data(), count) != ESP_OK) {
      recording = false;
      phase = Error;
      vTaskDelay(pdMS_TO_TICKS(200));
      continue;
    }
    level = ojoy::MeasureAudio(pcm.data(), pcm.size()).rms;
    if (recording) {
      if (!started)
        started = esp_timer_get_time();
      {
        std::lock_guard<std::mutex> guard(socket_mutex);
        if (socket_client && ws_up &&
            esp_websocket_client_send_bin(
                socket_client, reinterpret_cast<const char *>(pcm.data()),
                pcm.size() * 2, pdMS_TO_TICKS(200)) < 0) {
          recording = false;
          phase = Error;
        }
      }
      if (esp_timer_get_time() - started > 15000000)
        StopRecording();
    } else {
      started = 0;
      if (wake && ai_enabled && ws_up && phase == Idle &&
          wn->detect(wake, pcm.data()) > 0)
        StartRecording(false);
    }
  }
}
void PlaybackTask(void *) {
  Pcm pcm{};
  while (true) {
    if (xQueueReceive(playback, &pcm, pdMS_TO_TICKS(30)) == pdTRUE &&
        phase == Speaking) {
      gpio_set_level(ojoy::kAmp, 1);
      if (audio.WritePcm(pcm.samples, pcm.bytes / 2) != ESP_OK) {
        phase = Error;
        ending = true;
      }
    }
    if (ending && uxQueueMessagesWaiting(playback) == 0) {
      vTaskDelay(pdMS_TO_TICKS(100));
      gpio_set_level(ojoy::kAmp, 0);
      if (phase == Speaking)
        phase = Idle;
      ending = false;
    }
  }
}
void Report() {
  spotlight::LightState snapshot;
  {
    std::lock_guard<std::mutex> guard(state_mutex);
    snapshot = lights;
  }
  OJoyBle::Send(0x20, {uint8_t(snapshot.party), snapshot.flash, snapshot.dim,
                       snapshot.brightness, 21, uint8_t(snapshot.mask >> 24),
                       uint8_t(snapshot.mask >> 16),
                       uint8_t(snapshot.mask >> 8), uint8_t(snapshot.mask), 3});
  auto *telemetry = cJSON_CreateObject();
  cJSON_AddStringToObject(telemetry, "did", device_id.c_str());
  cJSON_AddStringToObject(telemetry, "kfw", "ojoy-test-0.3.1");
  cJSON_AddBoolToObject(telemetry, "flk", false);
  cJSON_AddNumberToObject(telemetry, "caps", 1);
  cJSON_AddBoolToObject(telemetry, "test", true);
  cJSON_AddBoolToObject(telemetry, "voice_online", ws_up);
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
  uint8_t motion[12]{};
  if (devices.imu_ok() &&
      devices.Read(devices.imu_address(), 0x35, motion, 12)) {
    const double x = ojoy::SignedLe16(motion), y = ojoy::SignedLe16(motion + 2),
                 z = ojoy::SignedLe16(motion + 4);
    cJSON_AddNumberToObject(telemetry, "roll", std::atan2(y, z) * 57.2957795);
    cJSON_AddNumberToObject(telemetry, "pitch",
                            std::atan2(-x, std::sqrt(y * y + z * z)) *
                                57.2957795);
  }
  uint8_t soc[2]{};
  if (devices.Read(ojoy::kGaugeAddress, 0x2c, soc, 2) && soc[1] == 0 &&
      soc[0] <= 100)
    cJSON_AddNumberToObject(telemetry, "bat", soc[0]);
  BleJson(0x21, telemetry);
  auto *wifi = cJSON_CreateObject();
  cJSON_AddNumberToObject(wifi, "st", wifi_state);
  {
    std::lock_guard<std::mutex> guard(config_mutex);
    cJSON_AddStringToObject(wifi, "s", ssid.c_str());
  }
  BleJson(0x33, wifi);
}
} // namespace

extern "C" void app_main() {
  ESP_ERROR_CHECK(nvs_flash_init());
  ssid = Load("ssid");
  password = Load("password");
  server = identity::kServer;
  owner_id = Load("owner");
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
  gpio_set_direction(ojoy::kButton, GPIO_MODE_INPUT);
  gpio_set_pull_mode(ojoy::kButton, GPIO_FLOATING);
  gpio_set_direction(ojoy::kBoot, GPIO_MODE_INPUT);
  gpio_set_pull_mode(ojoy::kBoot, GPIO_PULLUP_ONLY);
  ESP_ERROR_CHECK(devices.Init());
  ESP_ERROR_CHECK(screen.Init());
  ESP_ERROR_CHECK(audio.Init(devices.main_bus()));
  controls = xQueueCreate(8, sizeof(Control *));
  playback = xQueueCreate(32, sizeof(Pcm));
  if (!controls || !playback)
    ESP_ERROR_CHECK(ESP_ERR_NO_MEM);
  ESP_ERROR_CHECK(esp_netif_init());
  ESP_ERROR_CHECK(esp_event_loop_create_default());
  esp_netif_create_default_wifi_sta();
  wifi_init_config_t wifi = WIFI_INIT_CONFIG_DEFAULT();
  ESP_ERROR_CHECK(esp_wifi_init(&wifi));
  ESP_ERROR_CHECK(esp_event_handler_register(WIFI_EVENT, ESP_EVENT_ANY_ID,
                                             WifiEvent, nullptr));
  ESP_ERROR_CHECK(esp_event_handler_register(IP_EVENT, IP_EVENT_STA_GOT_IP,
                                             WifiEvent, nullptr));
  ESP_ERROR_CHECK(esp_wifi_set_storage(WIFI_STORAGE_RAM));
  ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_STA));
  ESP_ERROR_CHECK(esp_wifi_start());
  if (!ssid.empty())
    WifiConfig();
  OJoyBle::Start(Enqueue);
  auto task = [](TaskFunction_t fn, const char *label, uint32_t stack,
                 UBaseType_t priority) {
    if (xTaskCreate(fn, label, stack, nullptr, priority, nullptr) != pdPASS)
      ESP_ERROR_CHECK(ESP_ERR_NO_MEM);
  };
  task(ControlTask, "control", 8192, 4);
  task(NetworkTask, "network", 10240, 3);
  task(CaptureTask, "capture", 8192, 5);
  task(PlaybackTask, "playback", 4096, 5);
  int last_button = gpio_get_level(ojoy::kButton), idle_button = last_button;
  bool held = false;
  bool pair_opened = false;
  int64_t held_since = 0;
  int64_t last_change = 0, next_report = 0, next_draw = 0;
  ESP_LOGI(TAG,
           "OJoy test board %s; configure Wi-Fi and server through App BLE. No "
           "physical lamp/motor outputs.",
           device_id.c_str());
  while (true) {
    const auto now = esp_timer_get_time();
    const auto touch = devices.Touch();
    const bool touch_hold = touch.down && touch.x >= 100 && touch.x < 380 &&
                            touch.y >= 300 && touch.y < 420;
    int button = gpio_get_level(ojoy::kButton);
    if (button != last_button) {
      last_button = button;
      last_change = now;
    }
    bool down =
        touch_hold || (button != idle_button && now - last_change > 40000);
    if (down && !held)
      StartRecording(true);
    if (!down && held)
      StopRecording();
    held = down;
    const bool pair_down = !gpio_get_level(ojoy::kBoot);
    if (pair_down && !held_since)
      held_since = now;
    if (!pair_down) {
      held_since = 0;
      pair_opened = false;
    }
    if (pair_down && !pair_opened && held_since && now - held_since > 3000000) {
      pair_opened = true;
      Enqueue(0xf3, {});
    }
    if (now >= next_report || report_dirty.exchange(false)) {
      Report();
      next_report = now + 1000000;
    }
    if (now >= next_draw && screen.ready()) {
      screen.Clear(0);
      screen.Text(96, 65, "SPOTLIGHT OJOY", 0x07ff, 3);
      screen.Text(90, 110, "TEST BOARD / NO OUTPUT", 0xffe0, 2);
      screen.Text(90, 155, wifi_up ? "WIFI CONNECTED" : "APP: SET WIFI", 0xffff,
                  2);
      const char *labels[] = {"SERVER OFFLINE", "READY / SAY HELLO",
                              "LISTENING",      "THINKING",
                              "SPEAKING",       "AUDIO ERROR"};
      screen.Text(90, 200, labels[phase.load()], 0x07ff, 2);
      char text[40];
      std::snprintf(text, sizeof(text), "MIC RMS %d", level.load());
      screen.Text(90, 240, text, 0x07e0, 2);
      {
        std::lock_guard<std::mutex> guard(state_mutex);
        for (int group = 0; group < 8; ++group) {
          const auto bits = (lights.mask >> (group * 4)) & 7;
          uint16_t color = bits == 0 ? 0x2104 : (bits & 4 ? 0xfd20 : 0xffff);
          if ((lights.flash & (1 << group)) && (now / 250000) % 2)
            color = 0x2104;
          screen.Rect(105 + group * 34, 273, 28, 16, color);
        }
      }
      screen.Rect(100, 300, 280, 90, held ? 0x03e0 : 0x19ad);
      screen.Text(132, 335, "HOLD TO TALK", 0xffff, 3);
      screen.Text(90, 410, "WAKE: NI HAO XIAO ZHI", 0x8410, 1);
      screen.Text(105, 426, "BOOT 3S: ALLOW NEW PHONE", 0x8410, 1);
      screen.Text(105, 440, device_id.c_str(), 0x8410, 1);
      screen.Flush();
      next_draw = now + 200000;
    }
    vTaskDelay(pdMS_TO_TICKS(20));
  }
}
