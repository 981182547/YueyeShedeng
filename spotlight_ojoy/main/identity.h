#pragma once
#include <string>

namespace identity {
// The customer never configures this. Replace at release build time when HTTPS
// is ready.
constexpr char kServer[] = "http://101.201.141.90:8000";
bool Init(const std::string &mac);
std::string Sign(const std::string &message);
std::string SignWith(const std::string &hex_key, const std::string &message);
std::string Random(size_t bytes);
bool Hex(const std::string &value, size_t length);
bool Equal(const std::string &a, const std::string &b);
std::string Message(const std::string &purpose, const std::string &mac,
                    const std::string &id, const std::string &nonce,
                    const std::string &client = "");
std::string Activate(const std::string &mac);
} // namespace identity
