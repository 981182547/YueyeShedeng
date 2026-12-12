#include "ble_uart.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include <algorithm>
#include <atomic>
#include <cstring>
extern "C" {
#include "host/ble_hs.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"
void ble_store_config_init(void);
}

namespace {
// Nordic UART UUIDs, little-endian representation.
const ble_uuid128_t service =
    BLE_UUID128_INIT(0x9e, 0xca, 0xdc, 0x24, 0x0e, 0xe5, 0xa9, 0xe0, 0x93, 0xf3,
                     0xa3, 0xb5, 0x01, 0x00, 0x40, 0x6e);
const ble_uuid128_t rx =
    BLE_UUID128_INIT(0x9e, 0xca, 0xdc, 0x24, 0x0e, 0xe5, 0xa9, 0xe0, 0x93, 0xf3,
                     0xa3, 0xb5, 0x02, 0x00, 0x40, 0x6e);
const ble_uuid128_t tx =
    BLE_UUID128_INIT(0x9e, 0xca, 0xdc, 0x24, 0x0e, 0xe5, 0xa9, 0xe0, 0x93, 0xf3,
                     0xa3, 0xb5, 0x03, 0x00, 0x40, 0x6e);
std::atomic<uint16_t> connection{BLE_HS_CONN_HANDLE_NONE};
std::atomic<bool> subscribed{false};
std::atomic<bool> encrypted{false};
std::atomic<bool> queried{false};
std::atomic<int64_t> handshake_until{0};
constexpr char TAG[] = "SPOTLIGHT-BLE";
void LogLink(const char *event, int code) {
  constexpr auto caps = MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT;
  ESP_LOGI(TAG, "%s code=%d free=%u largest=%u min=%u", event, code,
           unsigned(heap_caps_get_free_size(caps)),
           unsigned(heap_caps_get_largest_free_block(caps)),
           unsigned(heap_caps_get_minimum_free_size(caps)));
}
std::atomic<uint32_t> link_epoch{0};
uint16_t tx_handle;
uint8_t address_type;
SemaphoreHandle_t send_mutex;
std::function<void(uint8_t, std::vector<uint8_t>)> receiver;
std::vector<uint8_t> input;
void Advertise();
int Gap(struct ble_gap_event *event, void *) {
  if (event->type == BLE_GAP_EVENT_CONNECT) {
    ++link_epoch;
    subscribed = encrypted = queried = false;
    input.clear();
    LogLink("connect", event->connect.status);
    if (!event->connect.status) {
      connection = event->connect.conn_handle;
      handshake_until = esp_timer_get_time() + 10000000;
      // RX requires WRITE_ENC. Let the phone finish discovery and initiate
      // encryption on its first write, rather than racing service discovery.
    } else {
      connection = BLE_HS_CONN_HANDLE_NONE;
      handshake_until = 0;
      Advertise();
    }
    if (receiver)
      receiver(0xf2, {});
  } else if (event->type == BLE_GAP_EVENT_DISCONNECT) {
    if (event->disconnect.conn.conn_handle != connection) return 0;
    ++link_epoch;
    connection = BLE_HS_CONN_HANDLE_NONE;
    handshake_until = 0;
    subscribed = encrypted = queried = false;
    input.clear();
    LogLink("disconnect", event->disconnect.reason);
    if (receiver)
      receiver(0xf2, {});
    Advertise();
  } else if (event->type == BLE_GAP_EVENT_ENC_CHANGE &&
             event->enc_change.conn_handle == connection) {
    ble_gap_conn_desc desc{};
    encrypted = !event->enc_change.status &&
                ble_gap_conn_find(connection, &desc) == 0 &&
                desc.sec_state.encrypted;
    if (!encrypted) {
      queried = false;
      input.clear();
    }
    LogLink("encryption", event->enc_change.status);
  } else if (event->type == BLE_GAP_EVENT_SUBSCRIBE &&
             event->subscribe.conn_handle == connection &&
             event->subscribe.attr_handle == tx_handle) {
    subscribed = event->subscribe.cur_notify;
    if (!subscribed) queried = false;
    ESP_LOGI(TAG, "notify=%d", int(subscribed.load()));
  } else if (event->type == BLE_GAP_EVENT_ADV_COMPLETE)
    Advertise();
  return 0;
}
void Advertise() {
  ble_hs_adv_fields fields{};
  fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
  fields.uuids128 = const_cast<ble_uuid128_t *>(&service);
  fields.num_uuids128 = 1;
  fields.uuids128_is_complete = 1;
  ble_gap_adv_set_fields(&fields);
  ble_hs_adv_fields scan{};
  const char *name = "Aurora-Knob-OJoy";
  scan.name = reinterpret_cast<const uint8_t *>(name);
  scan.name_len = std::strlen(name);
  scan.name_is_complete = 1;
  ble_gap_adv_rsp_set_fields(&scan);
  ble_gap_adv_params params{};
  params.conn_mode = BLE_GAP_CONN_MODE_UND;
  params.disc_mode = BLE_GAP_DISC_MODE_GEN;
  const int rc = ble_gap_adv_start(address_type, nullptr, BLE_HS_FOREVER,
                                   &params, Gap, nullptr);
  if (rc) LogLink("advertise failed", rc);
}
int Access(uint16_t handle, uint16_t, ble_gatt_access_ctxt *ctx, void *) {
  if (ctx->op != BLE_GATT_ACCESS_OP_WRITE_CHR)
    return BLE_ATT_ERR_READ_NOT_PERMITTED;
  if (handle != connection) return BLE_ATT_ERR_UNLIKELY;
  const size_t size = OS_MBUF_PKTLEN(ctx->om);
  if (size > 512 || input.size() + size > 4096) {
    input.clear();
    return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
  }
  const size_t offset = input.size();
  input.resize(offset + size);
  if (os_mbuf_copydata(ctx->om, 0, size, input.data() + offset)) {
    input.clear();
    return BLE_ATT_ERR_UNLIKELY;
  }
  while (input.size() >= 4) {
    if (input[0] != 0xa5) {
      input.erase(input.begin());
      continue;
    }
    const size_t length = (input[2] << 8) | input[3];
    if (length > 2048) {
      input.clear();
      return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    }
    if (input.size() < length + 4)
      break;
    const uint8_t op = input[1];
    // Internal control events can only originate from firmware tasks.
    if (op >= 0x80) {
      input.clear();
      return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    }
    std::vector<uint8_t> payload(input.begin() + 4, input.begin() + 4 + length);
    input.erase(input.begin(), input.begin() + 4 + length);
    // Restoring a bonded phone's CCCD does not mean the app is listening.
    // Wait for a complete query on the encrypted characteristic each session.
    if (op == 0x15 && !length && !queried) {
      queried = true;
      LogLink("status query, mtu", ble_att_mtu(handle));
    }
    receiver(op, std::move(payload));
  }
  return 0;
}
ble_gatt_chr_def characteristics[3]{};
ble_gatt_svc_def services[2]{};
} // namespace

void OJoyBle::Start(
    std::function<void(uint8_t, std::vector<uint8_t>)> receive) {
  receiver = std::move(receive);
  send_mutex = xSemaphoreCreateMutex();
  ESP_ERROR_CHECK(nimble_port_init());
  ble_hs_cfg.sm_io_cap = BLE_HS_IO_NO_INPUT_OUTPUT;
  ble_hs_cfg.sm_sc = 1;
  ble_hs_cfg.sm_bonding = 1;
  ble_hs_cfg.sm_our_key_dist =
      BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
  ble_hs_cfg.sm_their_key_dist =
      BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
  ble_hs_cfg.store_status_cb = ble_store_util_status_rr;
  ble_store_config_init();
  ble_svc_gap_init();
  ble_svc_gatt_init();
  ble_svc_gap_device_name_set("Aurora-Knob-OJoy");
  characteristics[0].uuid = &rx.u;
  characteristics[0].access_cb = Access;
  characteristics[0].flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_ENC;
  characteristics[1].uuid = &tx.u;
  // NimBLE validates access_cb for every characteristic, including notify-only.
  characteristics[1].access_cb = Access;
  characteristics[1].flags = BLE_GATT_CHR_F_NOTIFY;
  characteristics[1].val_handle = &tx_handle;
  services[0].type = BLE_GATT_SVC_TYPE_PRIMARY;
  services[0].uuid = &service.u;
  services[0].characteristics = characteristics;
  ESP_ERROR_CHECK(ble_gatts_count_cfg(services));
  ESP_ERROR_CHECK(ble_gatts_add_svcs(services));
  ESP_LOGI("SPOTLIGHT-BLE",
           "UART GATT registered; encrypted RX and notify TX ready");
  ble_hs_cfg.sync_cb = [] {
    if (ble_hs_id_infer_auto(0, &address_type) == 0)
      Advertise();
  };
  nimble_port_freertos_init([](void *) {
    nimble_port_run();
    nimble_port_freertos_deinit();
  });
}

bool OJoyBle::Connected() {
  return connection != BLE_HS_CONN_HANDLE_NONE && subscribed && encrypted &&
         queried;
}

bool OJoyBle::Handshaking() {
  return !Connected() && esp_timer_get_time() < handshake_until;
}

void OJoyBle::Send(uint8_t op, const std::vector<uint8_t> &payload) {
  if (!Connected() || payload.size() > 2048 || !send_mutex)
    return;
  const uint32_t epoch = link_epoch;
  // A missed periodic sample is harmless. Give binding and scan replies
  // more time, without letting a backlog of readings delay a user action.
  if (xSemaphoreTake(send_mutex, pdMS_TO_TICKS(op == 0x24 ? 20 : 350)) != pdTRUE)
    return;
  const uint16_t handle = connection.load();
  if (!Connected() || epoch != link_epoch) {
    xSemaphoreGive(send_mutex);
    return;
  }
  std::vector<uint8_t> frame;
  frame.reserve(payload.size() + 4);
  frame.insert(frame.end(), {0xa5, op, static_cast<uint8_t>(payload.size() >> 8),
                             static_cast<uint8_t>(payload.size())});
  frame.insert(frame.end(), payload.begin(), payload.end());
  const size_t chunk =
      std::clamp(static_cast<int>(ble_att_mtu(handle)) - 3, 20, 244);
  const auto current = [&]() {
    return Connected() && epoch == link_epoch && handle == connection;
  };
  for (size_t i = 0; i < frame.size() && current(); i += chunk) {
    const size_t count = std::min(chunk, frame.size() - i);
    bool sent = false;
    // Pace chunks on short ATT links. A busy host can take several BLE
    // connection intervals to free a buffer. NimBLE consumes each mbuf.
    if (i != 0) vTaskDelay(pdMS_TO_TICKS(chunk < 80 ? 12 : 4));
    for (int attempt = 0; attempt < 10 && current(); ++attempt) {
      auto *buffer = ble_hs_mbuf_from_flat(frame.data() + i, count);
      if (buffer && ble_gatts_notify_custom(handle, tx_handle, buffer) == 0) {
        sent = true;
        break;
      }
      vTaskDelay(pdMS_TO_TICKS(std::min(60, 10 * (attempt + 1))));
    }
    if (!sent) {
      if (current()) LogLink(i ? "partial frame" : "notify failed", op);
      // If no fragment went out, the stream is intact. Only an incomplete
      // length-prefixed frame requires a fresh connection.
      if (i && current())
        ble_gap_terminate(handle, BLE_ERR_REM_USER_CONN_TERM);
      break;
    }
  }
  xSemaphoreGive(send_mutex);
}
