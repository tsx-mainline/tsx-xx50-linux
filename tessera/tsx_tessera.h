// tsx_tessera.h: host helpers of the Tessera build for the xx50 panels
// (tessera/build.sh). The YAML lambdas of tsx-hw.yaml and of the generated
// core.yaml call them.
#pragma once

#include <arpa/inet.h>
#include <dirent.h>
#include <ifaddrs.h>
#include <netinet/in.h>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cerrno>
#include <cstring>
#include <string>

#include "esphome/core/log.h"

namespace tsx_tessera {

// The five front-panel keys of the TSS-752 (tsx-hw.yaml, the script
// tsx_key). The order is the one of the glass, top to bottom.
enum Key { K_POWER, K_HOME, K_LIGHTS, K_UP, K_DOWN, K_COUNT };
// A key press that is held this long is a long press.
constexpr uint32_t KEY_LONG_MS = 800;
struct KeyState {
  uint32_t pressed_at = 0;  // millis() of the press, 0 while the key is up
  bool woke = false;        // the press woke a dark screen: no action, no event
  bool long_sent = false;   // the long press was sent while the key was down
};
inline KeyState keys[K_COUNT];

// A "Name: <n> kB" line of a /proc file, in kB; -1 when it is not there.
inline long proc_kb(const char *path, const char *name) {
  FILE *f = fopen(path, "r");
  if (f == nullptr)
    return -1;
  const size_t len = strlen(name);
  char line[128];
  long kb = -1;
  while (fgets(line, sizeof line, f) != nullptr) {
    if (strncmp(line, name, len) == 0 && line[len] == ':') {
      kb = strtol(line + len + 1, nullptr, 10);
      break;
    }
  }
  fclose(f);
  return kb;
}

// The memory this program uses (VmRSS) and the memory the panel has free
// (MemAvailable), in MiB, for the sensors of tsx-hw.yaml. NAN when unknown.
inline float process_mib() {
  const long kb = proc_kb("/proc/self/status", "VmRSS");
  return kb < 0 ? NAN : kb / 1024.0f;
}
inline float available_mib() {
  const long kb = proc_kb("/proc/meminfo", "MemAvailable");
  return kb < 0 ? NAN : kb / 1024.0f;
}

// The free memory of the panel for Tessera's tile budget
// (runtime_tiles::heap_room): MemAvailable of /proc/meminfo, in bytes, at
// most MEM_REPORT_MAX. On the host the firmware has no heap figure of its
// own, so without this the editor never gets a memory figure. The firmware
// samples it once a minute.
// The add-on drops a memory answer with a figure of 16 MiB or more (its
// page_delivery.memory_of), and an ESP32 never has that much. The tiles of
// the TSS-752 take less than 300 KiB (128 tiles), so 8 MiB is room enough.
constexpr size_t MEM_REPORT_MAX = 8u * 1024u * 1024u;
inline size_t mem_available() {
  const long kb = proc_kb("/proc/meminfo", "MemAvailable");
  if (kb <= 0)
    return 0;
  const unsigned long long bytes = static_cast<unsigned long long>(kb) * 1024ULL;
  return bytes > MEM_REPORT_MAX ? MEM_REPORT_MAX : static_cast<size_t>(bytes);
}

// The backlight folder: $TSX_BACKLIGHT, else the first entry of
// /sys/class/backlight. Empty: no backlight.
inline const std::string &backlight_dir() {
  static const std::string dir = [] {
    const char *env = getenv("TSX_BACKLIGHT");
    if (env != nullptr && env[0] != '\0')
      return std::string(env);
    std::string found;
    if (DIR *d = opendir("/sys/class/backlight")) {
      while (struct dirent *e = readdir(d)) {
        if (e->d_name[0] == '.')
          continue;
        found = std::string("/sys/class/backlight/") + e->d_name;
        break;
      }
      closedir(d);
    }
    ESP_LOGI("tsx_tessera", "backlight: %s", found.empty() ? "none" : found.c_str());
    return found;
  }();
  return dir;
}

inline int read_int(const std::string &path) {
  int value = -1;
  if (FILE *f = fopen(path.c_str(), "r")) {
    if (fscanf(f, "%d", &value) != 1)
      value = -1;
    fclose(f);
  }
  return value;
}

inline bool write_int(const std::string &path, int value) {
  FILE *f = fopen(path.c_str(), "w");
  if (f == nullptr)
    return false;
  const bool ok = fprintf(f, "%d\n", value) > 0;
  return fclose(f) == 0 && ok;
}

// level 0.0 to 1.0 (the output state, after the gamma of the light).
inline void set_backlight(float level) {
  static int max = 0;
  static int last = -1;
  static bool failed = false;
  const std::string &dir = backlight_dir();
  if (dir.empty())
    return;
  if (max <= 0) {
    max = read_int(dir + "/max_brightness");
    if (max <= 0) {
      if (!failed)
        ESP_LOGW("tsx_tessera", "no max_brightness in %s", dir.c_str());
      failed = true;
      return;
    }
    // Another program can have blanked the backlight.
    write_int(dir + "/bl_power", 0);
  }
  if (level < 0.0f)
    level = 0.0f;
  if (level > 1.0f)
    level = 1.0f;
  int value = (int) lroundf(level * (float) max);
  if (level > 0.0f && value == 0)
    value = 1;
  if (value == last)
    return;
  if (!write_int(dir + "/brightness", value)) {
    if (!failed)
      ESP_LOGW("tsx_tessera", "cannot write %s/brightness: %s", dir.c_str(), strerror(errno));
    failed = true;
    return;
  }
  failed = false;
  last = value;
}

// The IPv4 address of the interface of the default route, or "" when there
// is none.
inline std::string default_ipv4() {
  char ifname[64] = "";
  if (FILE *f = fopen("/proc/net/route", "r")) {
    char line[256];
    char name[64];
    unsigned long dest, gateway;
    unsigned int flags;
    // The first line is the header.
    if (fgets(line, sizeof(line), f) != nullptr) {
      while (fgets(line, sizeof(line), f) != nullptr) {
        // RTF_UP is 0x1.
        if (sscanf(line, "%63s %lx %lx %x", name, &dest, &gateway, &flags) == 4 && dest == 0 && (flags & 1u) != 0) {
          strncpy(ifname, name, sizeof(ifname) - 1);
          ifname[sizeof(ifname) - 1] = '\0';
          break;
        }
      }
    }
    fclose(f);
  }
  if (ifname[0] == '\0')
    return "";
  std::string address;
  struct ifaddrs *list = nullptr;
  if (getifaddrs(&list) != 0)
    return "";
  for (struct ifaddrs *a = list; a != nullptr; a = a->ifa_next) {
    if (a->ifa_addr == nullptr || a->ifa_addr->sa_family != AF_INET || strcmp(a->ifa_name, ifname) != 0)
      continue;
    char text[INET_ADDRSTRLEN];
    const auto *in = reinterpret_cast<const struct sockaddr_in *>(a->ifa_addr);
    if (inet_ntop(AF_INET, &in->sin_addr, text, sizeof(text)) != nullptr) {
      address = text;
      break;
    }
  }
  freeifaddrs(list);
  return address;
}

}  // namespace tsx_tessera
