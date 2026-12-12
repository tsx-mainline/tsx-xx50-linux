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
#include <ctime>
#include <string>
#include <vector>
#include <algorithm>
#include <sys/stat.h>
#include <unistd.h>

#include "esphome/core/log.h"

namespace tsx_tessera {

// The five front-panel keys of the xx50 panels (tsx-hw.yaml, the script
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

// The backlight value that the program wrote last (the raw sysfs level), or
// -1 before the first write. publish_state() puts it in the screen state.
inline int last_backlight = -1;

// The shortest time in ms between two lower backlight levels, so that a fade
// down goes in fewer, larger steps. A higher level is written at once. 0:
// every level is written. The board file sets it (BACKLIGHT_STEP_MS);
// $TSX_BACKLIGHT_STEP_MS overrides it. The LED driver of the TSW-1050 dips
// for a moment after each lower level, so a fade of many small steps
// flickers there (docs/tessera.md, "Backlight").
inline int backlight_step_ms(int board_ms) {
  static const int ms = [board_ms] {
    const char *env = getenv("TSX_BACKLIGHT_STEP_MS");
    char *end = nullptr;
    long v = env != nullptr && env[0] != '\0' ? strtol(env, &end, 10) : -1;
    if (env != nullptr && env[0] != '\0' && (end == nullptr || *end != '\0' || v < 0 || v > 10000)) {
      ESP_LOGW("tsx_tessera", "TSX_BACKLIGHT_STEP_MS=%s is not 0 to 10000, using %d", env, board_ms);
      v = -1;
    }
    const int out = v >= 0 ? (int) v : board_ms;
    ESP_LOGI("tsx_tessera", "backlight step: %d ms", out);
    return out;
  }();
  return ms;
}

inline long long monotonic_ms() {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (long long) ts.tv_sec * 1000LL + ts.tv_nsec / 1000000;
}

// A lower level that waits for the step time (-1: none). flush_backlight()
// writes it.
inline int pending_backlight = -1;
inline long long last_backlight_write_ms = 0;

// Writes the raw level. False when the level cannot be written.
inline bool write_backlight(int value) {
  static bool failed = false;
  const std::string &dir = backlight_dir();
  if (!write_int(dir + "/brightness", value)) {
    if (!failed)
      ESP_LOGW("tsx_tessera", "cannot write %s/brightness: %s", dir.c_str(), strerror(errno));
    failed = true;
    return false;
  }
  failed = false;
  last_backlight = value;
  last_backlight_write_ms = monotonic_ms();
  return true;
}

// level 0.0 to 1.0 (the output state, after the gamma of the light).
// board_step_ms: BACKLIGHT_STEP_MS of the board file.
inline void set_backlight(float level, int board_step_ms = 0) {
  static int max = 0;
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
  const int step = backlight_step_ms(board_step_ms);
  if (step > 0 && last_backlight >= 0 && value < last_backlight &&
      monotonic_ms() - last_backlight_write_ms < step) {
    pending_backlight = value;
    return;
  }
  pending_backlight = -1;
  if (value == last_backlight)
    return;
  write_backlight(value);
}

// Writes a lower level that waited for the step time. The interval in
// tsx-hw.yaml calls it.
inline void flush_backlight(int board_step_ms = 0) {
  if (pending_backlight < 0)
    return;
  if (monotonic_ms() - last_backlight_write_ms < backlight_step_ms(board_step_ms))
    return;
  const int value = pending_backlight;
  pending_backlight = -1;
  if (value != last_backlight)
    write_backlight(value);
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

// ---- the run-time state files and the control folder -----------------------
// The other services of the panel read three small files of the panel app and
// send it commands in a folder (docs/panel-app.md of tsx-linux-common,
// "Control from the panel"). Tessera does not write or read them by itself,
// so publish_state() and take_control_lines() do it here. docs/tessera.md, "What other services see", lists what each
// service gets.

// $TSX_PANEL_APP_OUT_DIR (the service sets it for a program that runs as a
// user), else the places that a program that runs as root uses.
inline std::string out_path(const char *name) {
  const char *d = getenv("TSX_PANEL_APP_OUT_DIR");
  if (d != nullptr && d[0] != '\0')
    return std::string(d) + "/" + name;
  if (strcmp(name, "idled.state") == 0)
    return "/run/tsx-idled.state";
  if (strcmp(name, "panel-app.state") == 0)
    return "/run/tsx/panel-app.state";
  return std::string("/run/tsx/panel-app/") + name;
}

// Write a file atomically (a temporary file and a rename), mode 644.
inline bool write_file_atomic(const std::string &path, const std::string &text) {
  const std::string tmp = path + ".tmp";
  FILE *f = fopen(tmp.c_str(), "w");
  if (f == nullptr)
    return false;
  const bool ok = fwrite(text.data(), 1, text.size(), f) == text.size();
  if (fclose(f) != 0 || !ok || chmod(tmp.c_str(), 0644) != 0 || rename(tmp.c_str(), path.c_str()) != 0) {
    unlink(tmp.c_str());
    return false;
  }
  return true;
}

// What the state files say. brightness_pct is the normal level, standby_pct
// the standby level, standby_s the standby time (0 = no standby). lights is
// -1 without light bars, else 0 (off) or 1 (on), with the values of the
// first bar.
struct ScreenInfo {
  bool dimmed = false;  // in standby (including a Sleep from Home Assistant)
  bool dark = false;    // the screen is off: tsx-hw.yaml sets it for every standby
  int brightness_pct = 100;
  int standby_pct = 0;
  int standby_s = 0;
  bool ha_connected = false;
  int lights = -1, bri = 0, r = 0, g = 0, b = 0;
};

// Write the three state files when their text changes:
//  - idled.state ("on LEVEL", "on none" or "blank"): tsx-autoupdate installs
//    only while it says blank.
//  - panel-app.state (pid, started, first_frame, ha_connected, ha):
//    tsx-panelctl (has panel-app) and the health check of tsx-autoupdate.
//  - screen.state (screen, backlight, dim-timeout, blank-timeout, dim-level,
//    lights): tsx-panelctl get.
// Every standby (auto standby or Sleep) is a dark screen: nobody uses the
// panel, and the low standby and night levels of Tessera leave the glass
// black. Tessera has no blank time of its own, so blank-timeout is 0.
inline void publish_state(const ScreenInfo &s) {
  static const long started = (long) ::time(nullptr);
  static const long first_frame = started;  // this runs after the first loop of the display
  static long ha_since = 0;
  static std::string idled_text, app_text, screen_text;
  if (s.ha_connected && ha_since == 0)
    ha_since = (long) ::time(nullptr);
  char buf[256];
  std::string text;
  if (s.dark)
    text = "blank\n";
  else if (last_backlight < 0 && backlight_dir().empty())
    text = "on none\n";
  else
    text = "on " + std::to_string(last_backlight < 0 ? 0 : last_backlight) + "\n";
  if (text != idled_text && write_file_atomic(out_path("idled.state"), text))
    idled_text = text;
  snprintf(buf, sizeof buf, "pid %ld\nstarted %ld\nfirst_frame %ld\nha_connected %ld\nha %s\n", (long) getpid(), started,
           first_frame, ha_since, s.ha_connected ? "on" : "off");
  text = buf;
  if (text != app_text && write_file_atomic(out_path("panel-app.state"), text))
    app_text = text;
  snprintf(buf, sizeof buf, "screen %s\nbacklight %d\ndim-timeout %d\nblank-timeout 0\ndim-level %d\n",
           s.dark ? "off" : s.dimmed ? "dim" : "on", s.brightness_pct, s.standby_s, std::max(1, s.standby_pct));
  text = buf;
  if (s.lights >= 0) {
    snprintf(buf, sizeof buf, "lights %s %d %d %d %d\n", s.lights ? "on" : "off", s.bri, s.r, s.g, s.b);
    text += buf;
  }
  if (text != screen_text && write_file_atomic(out_path("screen.state"), text))
    screen_text = text;
}

// One command of tsx-panelctl for the panel app (control.d).
struct Control {
  enum Kind { NONE, SCREEN_ON, SCREEN_OFF, BACKLIGHT, LIGHTS } kind = NONE;
  int value = 0;  // BACKLIGHT: percent. LIGHTS: 1 = on and 0 = off, or the brightness with set.
  bool set = false;  // LIGHTS with a color
  int r = 0, g = 0, b = 0;
};

// Parse "screen on|off", "backlight P" (1 to 100), "lights on|off" and
// "lights BRIGHTNESS R G B" (1 to 100, 0 to 255 each). false: refuse the line.
inline bool parse_control(const std::string &line, Control &c) {
  char w[16], x[16];
  int a, r, g, b;
  char end;
  c = Control();
  if (sscanf(line.c_str(), "%15s %15s%c", w, x, &end) == 2 && strcmp(w, "screen") == 0) {
    if (strcmp(x, "on") == 0) { c.kind = Control::SCREEN_ON; return true; }
    if (strcmp(x, "off") == 0) { c.kind = Control::SCREEN_OFF; return true; }
    return false;
  }
  if (sscanf(line.c_str(), "backlight %d%c", &a, &end) == 1 && a >= 1 && a <= 100) {
    c.kind = Control::BACKLIGHT;
    c.value = a;
    return true;
  }
  if (sscanf(line.c_str(), "%15s %15s%c", w, x, &end) == 2 && strcmp(w, "lights") == 0) {
    if (strcmp(x, "on") != 0 && strcmp(x, "off") != 0)
      return false;
    c.kind = Control::LIGHTS;
    c.value = strcmp(x, "on") == 0;
    return true;
  }
  if (sscanf(line.c_str(), "lights %d %d %d %d%c", &a, &r, &g, &b, &end) == 4 && a >= 1 && a <= 100 && r >= 0 &&
      r <= 255 && g >= 0 && g <= 255 && b >= 0 && b <= 255) {
    c.kind = Control::LIGHTS;
    c.set = true;
    c.value = a;
    c.r = r; c.g = g; c.b = b;
    return true;
  }
  return false;
}

// The first line of each file in /run/tsx/panel-app/control.d, in the order
// of the file names. The files go away. Only plain files are read (no links),
// at most 16 files and 200 characters a line.
inline std::vector<std::string> take_control_lines() {
  std::vector<std::string> names, lines;
  const std::string dir = "/run/tsx/panel-app/control.d";
  DIR *d = opendir(dir.c_str());
  if (d == nullptr)
    return lines;
  while (struct dirent *e = readdir(d)) {
    if (e->d_name[0] != '.')
      names.push_back(e->d_name);
  }
  closedir(d);
  std::sort(names.begin(), names.end());
  if (names.size() > 16)
    names.resize(16);
  for (const auto &n : names) {
    const std::string path = dir + "/" + n;
    struct stat st;
    if (lstat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode)) {
      if (FILE *f = fopen(path.c_str(), "r")) {
        char buf[201];
        if (fgets(buf, sizeof buf, f) != nullptr) {
          std::string l = buf;
          while (!l.empty() && (l.back() == '\n' || l.back() == '\r'))
            l.pop_back();
          lines.push_back(l);
        }
        fclose(f);
      }
    }
    unlink(path.c_str());
  }
  return lines;
}

// ---- the setup banner --------------------------------------------------------
// While the pairing code of the setup page works, tsx-setupd writes
// /run/tsx-setup/screen.json: {"code", "port", "path", "addresses", "uptime"}.
// A new panel has no other way to show the code: the first setup needs it.

// The text of a JSON string or number value of "key" at the top of the object
// (no nesting, no escapes: the file is made by tsx-setupd). "" when it is
// missing. With array = true, the first element of an array.
inline std::string json_value(const std::string &json, const char *key, bool array = false) {
  const std::string k = std::string("\"") + key + "\"";
  size_t i = json.find(k);
  if (i == std::string::npos)
    return "";
  i = json.find(':', i + k.size());
  if (i == std::string::npos)
    return "";
  i++;
  while (i < json.size() && (json[i] == ' ' || json[i] == '\n'))
    i++;
  if (array) {
    if (i >= json.size() || json[i] != '[')
      return "";
    i++;
    while (i < json.size() && json[i] == ' ')
      i++;
  }
  std::string out;
  if (i < json.size() && json[i] == '"') {
    for (i++; i < json.size() && json[i] != '"' && json[i] != '\\' && out.size() < 64; i++)
      out += json[i];
  } else {
    for (; i < json.size() && (isdigit((unsigned char) json[i]) || json[i] == '-') && out.size() < 16; i++)
      out += json[i];
  }
  return out;
}

// The line of the banner, or "" while there is no valid file younger than
// 30 s (by its uptime field).
inline std::string setup_banner_text() {
  const char *env = getenv("TSX_PANEL_APP_SETUP_FILE");
  FILE *f = fopen(env != nullptr && env[0] != '\0' ? env : "/run/tsx-setup/screen.json", "r");
  if (f == nullptr)
    return "";
  char buf[2048];
  const size_t n = fread(buf, 1, sizeof buf - 1, f);
  fclose(f);
  const std::string json(buf, n);
  const std::string code = json_value(json, "code");
  const std::string written = json_value(json, "uptime");
  if (code.empty() || written.empty())
    return "";
  struct timespec ts;
  clock_gettime(CLOCK_BOOTTIME, &ts);
  const long age = (long) ts.tv_sec - atol(written.c_str());
  if (age < -5 || age > 30)
    return "";
  std::string port = json_value(json, "port");
  std::string path = json_value(json, "path");
  const std::string addr = json_value(json, "addresses", true);
  if (port.empty())
    port = "8080";
  if (path.empty())
    path = "/setup";
  if (addr.empty())
    return "Setup page: port " + port + "    Code: " + code;
  return "Setup: http://" + addr + ":" + port + path + "    Code: " + code;
}

}  // namespace tsx_tessera
