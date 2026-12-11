#include "identity.h"
#include "cJSON.h"
#include "esp_crt_bundle.h"
#include "esp_http_client.h"
#include "esp_random.h"
#include "mbedtls/md.h"
#include "nvs.h"
#include "nvs_flash.h"
#include <vector>

namespace identity {
namespace {
std::string factory_key;
std::string Read(nvs_handle_t nvs, const char *key) {
  size_t size = 0;
  if (nvs_get_str(nvs, key, nullptr, &size) != ESP_OK || size > 128 || !size)
    return "";
  std::vector<char> data(size);
  if (nvs_get_str(nvs, key, data.data(), &size) != ESP_OK)
    return "";
  return data.data();
}
std::string String(cJSON *json, const char *key) {
  auto *value = cJSON_GetObjectItemCaseSensitive(json, key);
  return cJSON_IsString(value) ? value->valuestring : "";
}
cJSON *Post(const char *path, const std::string &body) {
  const std::string url = std::string(kServer) + "/api/v1/activation/" + path;
  std::string response;
  esp_http_client_config_t cfg{};
  cfg.url = url.c_str();
  cfg.timeout_ms = 10000;
  cfg.crt_bundle_attach = esp_crt_bundle_attach;
  cfg.disable_auto_redirect = true;
  cfg.user_data = &response;
  cfg.event_handler = [](esp_http_client_event_t *event) -> esp_err_t {
    if (event->event_id == HTTP_EVENT_ON_DATA) {
      auto *text = static_cast<std::string *>(event->user_data);
      if (text->size() + event->data_len > 4096)
        return ESP_ERR_INVALID_SIZE;
      text->append(static_cast<const char *>(event->data), event->data_len);
    }
    return ESP_OK;
  };
  auto client = esp_http_client_init(&cfg);
  if (!client)
    return nullptr;
  esp_http_client_set_method(client, HTTP_METHOD_POST);
  esp_http_client_set_header(client, "Content-Type", "application/json");
  esp_http_client_set_post_field(client, body.data(), body.size());
  const auto result = esp_http_client_perform(client);
  const int status = esp_http_client_get_status_code(client);
  esp_http_client_cleanup(client);
  return result == ESP_OK && status == 200
             ? cJSON_ParseWithLength(response.data(), response.size())
             : nullptr;
}
} // namespace
bool Hex(const std::string &value, size_t length) {
  if (value.size() != length)
    return false;
  for (const char c : value)
    if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')))
      return false;
  return true;
}
bool Equal(const std::string &a, const std::string &b) {
  if (a.size() != b.size() || a.empty())
    return false;
  unsigned diff = 0;
  for (size_t i = 0; i < a.size(); ++i)
    diff |= static_cast<unsigned char>(a[i] ^ b[i]);
  return diff == 0;
}
bool Init(const std::string &mac) {
  if (nvs_flash_init_partition("identity") != ESP_OK)
    return false;
  nvs_handle_t nvs;
  if (nvs_open_from_partition("identity", "factory_id", NVS_READONLY, &nvs) !=
      ESP_OK)
    return false;
  const auto id = Read(nvs, "device_id");
  factory_key = Read(nvs, "key");
  nvs_close(nvs);
  if (id != mac || !Hex(factory_key, 64)) {
    factory_key.clear();
    return false;
  }
  return true;
}
std::string Random(size_t bytes) {
  std::vector<uint8_t> data(bytes);
  esp_fill_random(data.data(), data.size());
  const char digits[] = "0123456789abcdef";
  std::string result;
  for (uint8_t b : data) {
    result += digits[b >> 4];
    result += digits[b & 15];
  }
  return result;
}
std::string SignWith(const std::string &hex_key, const std::string &text) {
  if (!Hex(hex_key, 64))
    return "";
  unsigned char key[32], digest[32];
  for (int i = 0; i < 32; ++i)
    key[i] = std::stoi(hex_key.substr(i * 2, 2), nullptr, 16);
  if (mbedtls_md_hmac(mbedtls_md_info_from_type(MBEDTLS_MD_SHA256), key,
                      sizeof(key),
                      reinterpret_cast<const unsigned char *>(text.data()),
                      text.size(), digest))
    return "";
  const char digits[] = "0123456789abcdef";
  std::string result;
  for (auto b : digest) {
    result += digits[b >> 4];
    result += digits[b & 15];
  }
  return result;
}
std::string Sign(const std::string &text) {
  return SignWith(factory_key, text);
}
std::string Message(const std::string &purpose, const std::string &mac,
                    const std::string &id, const std::string &nonce,
                    const std::string &client) {
  return "spotlight-v1|" + purpose + "|" + mac + "|" + id + "|" + nonce + "|" +
         client;
}
std::string Activate(const std::string &mac) {
  if (factory_key.empty())
    return "";
  auto *challenge = Post("device/challenge", "{\"device_id\":\"" + mac + "\"}");
  const auto id = String(challenge, "challenge_id"),
             nonce = String(challenge, "nonce");
  cJSON_Delete(challenge);
  if (!Hex(id, 32) || !Hex(nonce, 64))
    return "";
  const auto proof = Sign(Message("activate", mac, id, nonce));
  auto *result = Post("device/complete", "{\"challenge_id\":\"" + id +
                                             "\",\"proof\":\"" + proof + "\"}");
  auto token = String(result, "access_token");
  if (String(result, "device_id") != mac || token.size() < 32 ||
      token.size() > 128 || token.find_first_of("\r\n ") != std::string::npos)
    token.clear();
  cJSON_Delete(result);
  return token;
}
} // namespace identity
