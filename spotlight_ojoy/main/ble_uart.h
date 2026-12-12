#pragma once
#include <cstdint>
#include <functional>
#include <vector>

class OJoyBle {
public:
  static void Start(std::function<void(uint8_t, std::vector<uint8_t>)> receive);
  static void Send(uint8_t op, const std::vector<uint8_t> &payload);
  static bool Connected();
  static bool Handshaking();
};
