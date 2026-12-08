#pragma once
#include <array>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace fcmu::dns {
using IPv4 = std::array<uint8_t, 4>;
bool allowed_host(std::string_view name);
bool public_ipv4(const IPv4& address);
std::vector<uint8_t> make_query(std::string_view host, uint16_t id);
std::vector<IPv4> parse_answer(const uint8_t* packet, size_t size,
                               std::string_view host, uint16_t id);
// A connected UDP socket is bound to the explicitly selected Android Network
// before sending. On failure the resolver never tries an unrelated server.
using BindSocket = int (*)(uint64_t network, int fd);
std::vector<IPv4> query(std::string_view host, const std::vector<IPv4>& servers,
                        uint64_t network, BindSocket bind, const char** reason = nullptr);
}
