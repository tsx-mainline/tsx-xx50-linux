// The live camera view of Tessera (live_view.h) in the ESPHome host program of the TSS-752 (tsx-xx50-linux,
// docs/tessera.md). gen.py copies this file into components/smart_display/ of the Tessera tree, and the patch
// patches/0001-live-view-host.patch turns it on for a host build: smart_display/__init__.py defines USE_LIVE_VIEW,
// links libjpeg-turbo and binds LVGL and the display; live_view.cpp stays the P4's.
//
// The P4 code decodes with its hardware decoder and copies each picture into the panel's frame buffer past LVGL. This
// file does the same with the means of the panel:
// - Each stream has a thread. It reads the multipart stream with live_view::Reader, decodes each JPEG with
//   libjpeg-turbo (NEON) straight to RGB565, at 1/8, 1/4, 1/2 or 1/1 of its size (or up to 2x, smoothed by the
//   decoder, for a small camera), scales it to the size that live_view::fit or live_view::cut gives, lays the tile's
//   look over it (live_view::compose) and turns it as LVGL turns its drawing.
// - The thread gives the finished picture to the main loop and wakes it. A picture that the main loop did not take
//   yet is replaced by the newer one (latest wins; misses() counts the replaced pictures).
// - On the main loop (an LVGL timer, between two LVGL refreshes) the picture goes into the RAM copy of the screen of
//   the display (tsx_drm draw_pixels_at), and tsx_drm shows it with its next page flip. Nothing of this runs while
//   LVGL draws, so no lock is necessary between LVGL and the streams.
// - LVGL keeps out of the area of each stream that shows a picture: the same filter of the invalidated areas as on
//   the P4 (keep_out), and the same events to the owner (tick).
// A stream has no sound: the panel has no speaker for Tessera. A picture that the app marks as a still starts the
// loader on a tile, and the first picture that is not a still tells Event::LIVE.
#include "live_view.h"
#if defined(USE_LIVE_VIEW) && defined(SCREEN_PICTURES) && defined(USE_HOST)
#include <atomic>
#include <cerrno>
#include <csetjmp>
#include <cstdio>
#include <ctime>
#include <mutex>
#include <pthread.h>
#include <sys/socket.h>
#include <unistd.h>
#include <vector>

#include <jpeglib.h>

#include "esphome/components/display/display.h"
#include "esphome/components/lvgl/lvgl_esphome.h"
#include "esphome/core/hal.h"
#include "esphome/core/log.h"
#include "esphome/core/wake.h"
#include "lvgl.h"
#include "lvgl_private.h"  // lv_inv_area, lv_area_intersect and the display's list of areas

namespace live_view {

static const char *const TAG = "live";
// What the engine of the P4 takes (picture_engine::limits()): the host build of picture_engine.h has no engine, so
// the program has its own numbers.
constexpr size_t MAX_PICTURE = 1024 * 1024;  // the picture of a full view
constexpr size_t TILE_PICTURE = 384 * 1024;  // the picture of a tile
constexpr int HOST_STREAMS = 4;              // streams at once, as on a P4
constexpr size_t CHUNK = 16 * 1024;
constexpr uint32_t WAIT_MS = 500;  // a read waits this long, so the thread sees a stop within it

static esphome::lvgl::LvglComponent *lvgl = nullptr;
static esphome::display::Display *display = nullptr;
void bind(esphome::lvgl::LvglComponent *component) { lvgl = component; }
void bind_display(esphome::display::Display *d) { display = d; }
static int turn_now() { return lvgl ? static_cast<int>(lvgl->get_rotation()) : 0; }
bool available() {
  return lvgl != nullptr && display != nullptr && display->get_native_width() > 0 && display->get_native_height() > 0;
}
bool full_view() { return available(); }
bool has_speaker() { return false; }
void mute(Handle, bool) {}
// The screen's own camera: the panel has none.
void own_offer() {}
bool own_offered() { return false; }
bool own_wanted() { return false; }
void own_frame(const uint8_t *, int, int, bool) {}
// Pictures that a newer picture replaced before the main loop drew them, all streams since the start.
static std::atomic<uint32_t> replaced_total{0};
uint32_t misses() { return replaced_total.load(); }

static uint32_t now_us() {
  timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return static_cast<uint32_t>(ts.tv_sec * 1000000ull + ts.tv_nsec / 1000);
}

// ---- One stream ----
struct Frame {
  std::vector<uint16_t> px;  // RGB565 as the panel has it: panel.w x panel.h
  Rect at;                   // where it lies as LVGL lays out the screen
  Rect panel;                // where it lies on the panel
  int turn = 0;
  uint32_t got_us = 0;  // when the last byte of its JPEG came
};
struct Stream {
  std::string url;
  Rect area;
  Look look;
  std::vector<uint32_t> name;  // the stream's own copy of look.name
  int turn = 0, panel_w = 0, panel_h = 0;
  std::atomic<bool> stopping{false}, done{false}, failed{false}, live{false};
  bool told_live = false;
  size_t input_size = 0;
  // The main loop's own: LVGL keeps out of `spot` from the first picture on, until close().
  bool armed = false;
  Rect spot, spot_told;
  // The thread's newest picture, which the main loop takes.
  std::mutex lock;
  Frame ready;
  bool has_ready = false;
  Frame showing;  // the main loop's
  std::atomic<uint32_t> decoded{0}, bytes{0}, decode_us{0}, layout_us{0}, skipped{0}, replaced{0};
  std::atomic<uint32_t> connected_ms{0}, answered_ms{0}, first_bytes_ms{0};
  // The first picture (written by the thread before its `decoded`, read after the main loop drew it): its size, its
  // bytes and the decoder's scale in eighths.
  std::atomic<uint32_t> first_w{0}, first_h{0}, first_size{0}, first_eighths{0};
  uint32_t started_at = 0;
  pthread_t worker{};
  bool joinable = false;
  // The main loop's own: what it drew, and the report of the last REPORT_MS.
  uint32_t shown = 0, draw_us = 0, latency_us = 0;
  bool told_first = false;
  uint32_t reported_at = 0, reported_shown = 0, reported_decoded = 0, reported_bytes = 0, reported_decode = 0,
           reported_layout = 0, reported_draw = 0, reported_latency = 0;
};
static Stream *streams[MAX_STREAMS] = {};

// ---- LVGL stays out of a live picture's room (as live_view.cpp, "LVGL stays out of a live picture's room") ----
static bool filtering = false;
static lv_area_t lv_rect(const Rect &r) { return {r.x, r.y, r.x + r.w - 1, r.y + r.h - 1}; }
static lv_area_t room_of(const Stream &s) { return lv_rect(s.spot.empty() ? s.area : s.spot); }
static void invalidate(const lv_area_t &part) { lv_inv_area(lv_display_get_default(), &part); }
static bool covered(const lv_area_t &a) {
  for (auto *o : streams) {
    if (!o || !o->armed) continue;
    const lv_area_t room = room_of(*o);
    lv_area_t common;
    if (lv_area_intersect(&common, &a, &room)) return true;
  }
  return false;
}
constexpr int MAX_PIECES = LV_INV_BUF_SIZE;
static lv_area_t pieces[MAX_PIECES], next_pieces[MAX_PIECES], kept[LV_INV_BUF_SIZE];
static int cut_out(const lv_area_t &area) {
  int count = 1;
  pieces[0] = area;
  for (auto *s : streams) {
    if (!s || !s->armed) continue;
    const lv_area_t room = room_of(*s);
    int made = 0;
    for (int i = 0; i < count; ++i) {
      const lv_area_t r = pieces[i];
      lv_area_t common;
      if (!lv_area_intersect(&common, &r, &room)) {
        if (made == MAX_PIECES) return -1;
        next_pieces[made++] = r;
        continue;
      }
      const lv_area_t parts[4] = {{r.x1, r.y1, r.x2, room.y1 - 1}, {r.x1, room.y2 + 1, r.x2, r.y2},
                                  {r.x1, common.y1, room.x1 - 1, common.y2}, {room.x2 + 1, common.y1, r.x2, common.y2}};
      const bool there[4] = {r.y1 < room.y1, r.y2 > room.y2, r.x1 < room.x1, r.x2 > room.x2};
      for (int k = 0; k < 4; ++k) {
        if (!there[k]) continue;
        if (made == MAX_PIECES) return -1;
        next_pieces[made++] = parts[k];
      }
    }
    count = made;
    for (int i = 0; i < count; ++i) pieces[i] = next_pieces[i];
  }
  return count;
}
static void keep_out(lv_event_t *) {
  lv_display_t *d = lv_display_get_default();
  int count = 0;
  bool whole = false;
  for (uint32_t i = 0; i < d->inv_p && !whole; ++i) {
    if (d->inv_area_joined[i]) continue;
    const lv_area_t &area = d->inv_areas[i];
    if (!covered(area)) {
      kept[count++] = area;
      continue;
    }
    const int made = cut_out(area);
    if (made < 0 || count + made > LV_INV_BUF_SIZE) {
      whole = true;
      break;
    }
    for (int k = 0; k < made; ++k) kept[count++] = pieces[k];
  }
  if (whole) {
    const lv_area_t glass = {0, 0, lv_display_get_horizontal_resolution(d) - 1, lv_display_get_vertical_resolution(d) - 1};
    const int made = cut_out(glass);
    if (made < 0) return;
    count = 0;
    for (int k = 0; k < made; ++k) kept[count++] = pieces[k];
  }
  for (int i = 0; i < count; ++i) {
    lv_display_send_event(d, LV_EVENT_INVALIDATE_AREA, &kept[i]);
    d->inv_areas[i] = kept[i];
    d->inv_area_joined[i] = 0;
  }
  d->inv_p = count;
}

// ---- The main loop draws the newest picture of each stream ----
static lv_timer_t *drawer = nullptr;
static void draw_pictures(lv_timer_t *) {
  const int turn = turn_now();
  bool drew = false;
  for (auto *s : streams) {
    if (!s || s->stopping || s->done.load(std::memory_order_acquire)) continue;
    {
      std::lock_guard<std::mutex> hold(s->lock);
      if (!s->has_ready) continue;
      std::swap(s->showing, s->ready);
      s->has_ready = false;
    }
    const Frame &f = s->showing;
    if (f.turn != turn || f.panel.empty()) continue;  // tick() ends the stream (TURNED)
    const uint32_t t0 = now_us();
    s->spot = f.at;
    s->armed = true;  // from now on LVGL draws nothing here
    display->draw_pixels_at(f.panel.x, f.panel.y, f.panel.w, f.panel.h, reinterpret_cast<const uint8_t *>(f.px.data()),
                            esphome::display::COLOR_ORDER_RGB, esphome::display::COLOR_BITNESS_565, false, 0, 0, 0);
    const uint32_t t1 = now_us();
    s->draw_us += t1 - t0;
    s->latency_us += t1 - f.got_us;
    s->shown++;
    drew = true;
  }
  // tsx_drm shows the change in its next loop(): the next pass of the main loop, at once.
  if (drew) esphome::wake_loop_threadsafe();
}
static void watch_lvgl() {
  if (!drawer) drawer = lv_timer_create(draw_pictures, 1, nullptr);
  lv_timer_resume(drawer);
  if (filtering) return;
  lv_display_add_event_cb(lv_display_get_default(), keep_out, LV_EVENT_RENDER_START, nullptr);
  filtering = true;
}
static void unwatch_lvgl_when_alone() {
  for (auto *o : streams)
    if (o) return;
  if (drawer) lv_timer_pause(drawer);
  if (!filtering) return;
  lv_display_remove_event_cb_with_user_data(lv_display_get_default(), keep_out, nullptr);
  filtering = false;
}

// ---- The thread: decode, lay out, hand over ----
struct JpegError {
  jpeg_error_mgr mgr;
  jmp_buf jump;
};
static void jpeg_fail(j_common_ptr c) { longjmp(reinterpret_cast<JpegError *>(c->err)->jump, 1); }
static void jpeg_quiet(j_common_ptr, int) {}

struct Work {
  jpeg_decompress_struct jpeg{};
  JpegError error{};
  std::vector<uint8_t> input;
  std::vector<uint16_t> decoded;  // the decoder's picture
  std::vector<JSAMPROW> rows;
  std::vector<uint16_t> laid;  // the picture in its room, as LVGL lays out the screen
  std::vector<int> xs;
  Frame frame;  // the next picture for the main loop
};

// Everything a live tile lays over its picture: the shade, then the corners and the name, one blend a pixel (the
// P4 does it with live_view::Overlay; the host program has the time to blend each pixel of a small card).
static void compose(uint16_t *px, int stride, int w, int h, const Look &look) {
  if (!look.tile) return;
  for (int y = 0; y < h; ++y) {
    uint16_t *row = px + static_cast<size_t>(y) * stride;
    const unsigned shade = look.fade ? fade_at(y, h) : 0;
    for (int x = 0; x < w; ++x) {
      if (shade) row[x] = blend(row[x], 0, shade);
      const Cover c = marks_at(look, w, h, x, y);
      if (c.alpha) row[x] = blend(row[x], c.color, c.alpha);
    }
  }
}

// Copies the block bx, by, bw x bh of `src` (sw pixels a row), scaled to ow x oh (nearest pixel), to ox, oy of `dst`.
static void scale_block(const uint16_t *src, int sw, int bx, int by, int bw, int bh, uint16_t *dst, int dw, int ox,
                        int oy, int ow, int oh, std::vector<int> &xs) {
  if (bw == ow && bh == oh) {
    for (int y = 0; y < oh; ++y)
      memcpy(dst + static_cast<size_t>(oy + y) * dw + ox, src + static_cast<size_t>(by + y) * sw + bx,
             static_cast<size_t>(ow) * 2);
    return;
  }
  xs.resize(ow);
  for (int x = 0; x < ow; ++x) xs[x] = bx + static_cast<int>((2ll * x + 1) * bw / (2ll * ow));
  for (int y = 0; y < oh; ++y) {
    const uint16_t *row = src + static_cast<size_t>(by + static_cast<int>((2ll * y + 1) * bh / (2ll * oh))) * sw;
    uint16_t *out = dst + static_cast<size_t>(oy + y) * dw + ox;
    for (int x = 0; x < ow; ++x) out[x] = row[xs[x]];
  }
}

// Turns w x h (as LVGL lays it out) as LVGL turns its drawing (live_view::on_panel): into `out`, h x w for 90 and 270.
static void turn_into(const uint16_t *in, int w, int h, int turn, uint16_t *out) {
  for (int y = 0; y < h; ++y) {
    const uint16_t *row = in + static_cast<size_t>(y) * w;
    for (int x = 0; x < w; ++x) {
      size_t at;
      if (turn == 90) at = static_cast<size_t>(x) * h + (h - 1 - y);
      else if (turn == 180) at = static_cast<size_t>(h - 1 - y) * w + (w - 1 - x);
      else at = static_cast<size_t>(w - 1 - x) * h + y;  // 270
      out[at] = row[x];
    }
  }
}

// The decoder's scale for a block of bw x bh that must cover ow x oh: in eighths. A smaller picture comes down with
// the fast (NEON) sizes 1/8, 1/4, 1/2 and 1/1; a picture that is too small goes up to 2x in the decoder, which is
// smoother than the nearest pixel.
static int eighths_for(int bw, int bh, int ow, int oh) {
  for (int e : {1, 2, 4, 8})
    if (bw * e / 8 >= ow && bh * e / 8 >= oh) return e;
  for (int e = 9; e <= 16; ++e)
    if (bw * e / 8 >= ow && bh * e / 8 >= oh) return e;
  return 16;
}

// One picture of `length` bytes in w.input: decoded, laid out and given to the main loop. False: the stream stops.
static bool show(Stream &s, Work &w, size_t length, uint32_t got_us, bool still) {
  jpeg_decompress_struct &c = w.jpeg;
  const uint32_t t0 = now_us();
  if (setjmp(w.error.jump)) {
    jpeg_abort_decompress(&c);
    if (s.skipped.fetch_add(1) == 0) ESP_LOGW(TAG, "a picture of the stream is not a JPEG that decodes");
    return true;
  }
  jpeg_mem_src(&c, w.input.data(), static_cast<unsigned long>(length));
  if (jpeg_read_header(&c, TRUE) != JPEG_HEADER_OK) {
    jpeg_abort_decompress(&c);
    s.skipped++;
    return true;
  }
  const int pw = static_cast<int>(c.image_width), ph = static_cast<int>(c.image_height);
  // Where it goes: a full view's picture as large as fits its room, a tile's cut or fitted into its card.
  int sixteenths = 0;
  Rect where;
  picture_engine::Cut into;
  if (s.look.tile) {
    into = picture_engine::cut(pw, ph, s.area.w, s.area.h, s.look.contain);
    if (into.ok) where = s.area;
  } else {
    const picture_engine::Fit f = picture_engine::fit(pw, ph, s.area.x, s.area.y, s.area.w, s.area.h);
    sixteenths = f.scale;
    where = Rect{f.x, f.y, f.w, f.h};
    into.in_w = pw, into.in_h = ph, into.out_w = where.w, into.out_h = where.h;
  }
  if (where.empty()) {
    jpeg_abort_decompress(&c);
    if (s.skipped.fetch_add(1) == 0)
      ESP_LOGW(TAG, "a picture of %dx%d does not fit its room (%dx%d)", pw, ph, s.area.w, s.area.h);
    return true;
  }
  const int eighths = eighths_for(into.in_w, into.in_h, into.out_w, into.out_h);
  c.scale_num = static_cast<unsigned>(eighths);
  c.scale_denom = 8;
  c.out_color_space = JCS_RGB565;
  c.dither_mode = JDITHER_NONE;  // the NEON conversion to RGB565
  c.dct_method = JDCT_IFAST;
  jpeg_start_decompress(&c);
  const int dw = static_cast<int>(c.output_width), dh = static_cast<int>(c.output_height);
  w.decoded.resize(static_cast<size_t>(dw) * dh);
  w.rows.resize(dh);
  for (int y = 0; y < dh; ++y) w.rows[y] = reinterpret_cast<JSAMPROW>(w.decoded.data() + static_cast<size_t>(y) * dw);
  while (c.output_scanline < c.output_height)
    jpeg_read_scanlines(&c, w.rows.data() + c.output_scanline, c.output_height - c.output_scanline);
  jpeg_finish_decompress(&c);
  const uint32_t t1 = now_us();
  // The block of the decoded picture that goes into the room.
  const int bx = into.in_x * dw / pw, by = into.in_y * dh / ph;
  const int bw = std::max(1, std::min(dw - bx, into.in_w * dw / pw)), bh = std::max(1, std::min(dh - by, into.in_h * dh / ph));
  const int lw = where.w, lh = where.h;
  w.laid.resize(static_cast<size_t>(lw) * lh);
  if (s.look.tile) {
    if (!into.covers(lw, lh)) std::fill(w.laid.begin(), w.laid.end(), 0);
    scale_block(w.decoded.data(), dw, bx, by, bw, bh, w.laid.data(), lw, into.out_x, into.out_y, into.out_w, into.out_h,
                w.xs);
    compose(w.laid.data(), lw, lw, lh, s.look);
    int lx = 0, ly = 0;
    if (still && loader_spot(s.look, lw, lh, lx, ly)) draw_loader(w.laid.data(), lw, lx, ly, s.look, esphome::millis());
  } else {
    scale_block(w.decoded.data(), dw, bx, by, bw, bh, w.laid.data(), lw, 0, 0, lw, lh, w.xs);
  }
  Frame &f = w.frame;
  f.turn = s.turn;
  f.at = where;
  f.panel = on_panel(where, s.turn, s.panel_w, s.panel_h);
  f.got_us = got_us;
  if (s.turn == 0) {
    std::swap(f.px, w.laid);
  } else {
    f.px.resize(w.laid.size());
    turn_into(w.laid.data(), lw, lh, s.turn, f.px.data());
  }
  const uint32_t t2 = now_us();
  s.decode_us += t1 - t0;
  s.layout_us += t2 - t1;
  if (s.decoded == 0) {
    s.first_w = pw;
    s.first_h = ph;
    s.first_size = static_cast<uint32_t>(length);
    s.first_eighths = eighths;
  }
  s.decoded++;
  if (!still) s.live.store(true, std::memory_order_release);
  {
    std::lock_guard<std::mutex> hold(s.lock);
    if (s.has_ready) {
      s.replaced++;
      replaced_total++;
    }
    std::swap(s.ready, f);
    s.has_ready = true;
  }
  esphome::wake_loop_threadsafe();
  return true;
}

static void stream(Stream &s) {
  const auto address = http_get::split(s.url);
  const int fd = address.ok ? http_get::connect_to(address, WAIT_MS) : -1;
  if (fd < 0) {
    ESP_LOGW(TAG, "no connection to %s:%u", address.host.c_str(), address.port);
    s.failed = true;
    return;
  }
  s.connected_ms = esphome::millis() - s.started_at;
  // HTTP/1.0: the add-on answers without chunks, and ends the stream when it closes the connection.
  if (!http_get::send_all(fd, "GET " + address.path + " HTTP/1.0\r\nHost: " + address.host + "\r\n\r\n")) {
    ::close(fd);
    s.failed = true;
    return;
  }
  auto *w = new Work();
  w->jpeg.err = jpeg_std_error(&w->error.mgr);
  w->error.mgr.error_exit = jpeg_fail;
  w->error.mgr.emit_message = jpeg_quiet;
  jpeg_create_decompress(&w->jpeg);
  w->input.resize(s.input_size);
  std::vector<uint8_t> chunk(CHUNK);
  Reader reader(s.input_size);
  uint32_t heard = esphome::millis();
  while (!s.stopping) {
    const ssize_t n = recv(fd, chunk.data(), chunk.size(), 0);
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR)) {
      if (esphome::millis() - heard < QUIET_MS) continue;
      ESP_LOGW(TAG, "the stream went quiet");
      s.failed = true;
      break;
    }
    if (n <= 0) {
      if (!s.stopping) ESP_LOGW(TAG, "the stream ended (%d, errno %d)", static_cast<int>(n), errno);
      s.failed = !s.stopping;
      break;
    }
    heard = esphome::millis();
    if (s.bytes == 0) s.first_bytes_ms = heard - s.started_at;
    s.bytes += static_cast<uint32_t>(n);
    bool go_on = true;
    const bool ok = reader.feed(
        chunk.data(), static_cast<size_t>(n),
        [&](size_t length, bool audio) -> uint8_t * {
          if (audio || length > w->input.size()) return nullptr;  // no sound here; a part too large is skipped
          return w->input.data();
        },
        [&](size_t length, bool audio) {
          if (!audio && go_on && !s.stopping) go_on = show(s, *w, length, now_us(), reader.still());
        });
    if (!ok) {
      ESP_LOGW(TAG, "not a stream of pictures (answer %d)", reader.status());
      s.failed = true;
      break;
    }
    if (!go_on) break;
    if (!s.answered_ms && reader.status()) s.answered_ms = esphome::millis() - s.started_at;
  }
  ::close(fd);
  jpeg_destroy_decompress(&w->jpeg);
  delete w;
}

static void *thread_main(void *arg) {
  auto *s = static_cast<Stream *>(arg);
  pthread_setname_np(pthread_self(), "live_view");
  stream(*s);
  s->done.store(true, std::memory_order_release);
  esphome::wake_loop_threadsafe();
  return nullptr;
}

bool ending() { return census(streams).ending > 0; }
bool room_for_another() { return room_for(census(streams), HOST_STREAMS); }
bool beside() { return live_view::beside(HOST_STREAMS); }
size_t held_bytes() {
  size_t held = 0;
  for (auto *s : streams)
    if (s && !s->stopping) held += s->input_size + static_cast<size_t>(std::max(0, s->area.w)) * std::max(0, s->area.h) * 2;
  return held;
}

Handle open(const std::string &url, const Rect &area, const Look &look, bool, audio_owner::Role) {
  if (!available() || area.empty() || !room_for_another()) return -1;
  int slot = -1;
  for (int i = 0; i < MAX_STREAMS && slot < 0; ++i)
    if (!streams[i]) slot = i;
  if (slot < 0) return -1;
  auto *s = new Stream();
  s->url = url;
  s->area = area;
  s->look = look;
  s->look.name = nullptr;
  s->input_size = look.tile ? TILE_PICTURE : MAX_PICTURE;
  s->turn = turn_now();
  s->panel_w = display->get_native_width();
  s->panel_h = display->get_native_height();
  s->started_at = s->reported_at = esphome::millis();
  // The name as LVGL drew it, the stream's own copy: its owner may draw the card again meanwhile.
  if (look.tile && look.name && look.name_w > 0 && look.name_h > 0) {
    const int stride = look.name_stride ? look.name_stride : look.name_w;
    s->name.resize(static_cast<size_t>(look.name_w) * look.name_h);
    for (int y = 0; y < look.name_h; ++y)
      memcpy(s->name.data() + static_cast<size_t>(y) * look.name_w, look.name + static_cast<size_t>(y) * stride,
             static_cast<size_t>(look.name_w) * 4);
    s->look.name = s->name.data();
    s->look.name_stride = look.name_w;
  }
  if (pthread_create(&s->worker, nullptr, thread_main, s) != 0) {
    ESP_LOGW(TAG, "no thread for another stream");
    delete s;
    return -1;
  }
  s->joinable = true;
  streams[slot] = s;
  watch_lvgl();
  ESP_LOGI(TAG, "stream %d into %dx%d at %d,%d%s, turned %d", slot, area.w, area.h, area.x, area.y,
           look.tile ? (look.contain ? " (a tile, whole picture)" : " (a tile)") : "", s->turn);
  return slot;
}

void close(Handle handle) {
  if (handle < 0 || handle >= MAX_STREAMS || !streams[handle]) return;
  Stream &s = *streams[handle];
  s.stopping = true;
  // The main loop draws no picture of it after this, and LVGL draws there again.
  if (s.armed) {
    s.armed = false;
    invalidate(lv_rect(s.area));
  }
}

static void report(int slot, Stream &s, uint32_t now, bool last) {
  const uint32_t span = now - s.reported_at;
  if (span == 0) return;
  const uint32_t shown = s.shown, decoded = s.decoded, bytes = s.bytes, decode = s.decode_us, layout = s.layout_us;
  const uint32_t frames = shown - s.reported_shown, made = decoded - s.reported_decoded;
  ESP_LOGI(TAG,
           "%s %d: %.1f pictures/s on the glass (%.1f decoded), %u KB/s, decoding %.1f ms, laying out %.1f ms and drawing "
           "%.1f ms a picture, %.0f ms from its last byte to the screen copy, %u replaced by a newer one and %u skipped "
           "in all",
           last ? "ended" : "stream", slot, frames * 1000.0f / span, made * 1000.0f / span,
           (unsigned) ((bytes - s.reported_bytes) / span), made ? (decode - s.reported_decode) / 1000.0f / made : 0.0f,
           made ? (layout - s.reported_layout) / 1000.0f / made : 0.0f,
           frames ? (s.draw_us - s.reported_draw) / 1000.0f / frames : 0.0f,
           frames ? (s.latency_us - s.reported_latency) / 1000.0f / frames : 0.0f, (unsigned) s.replaced.load(),
           (unsigned) s.skipped.load());
  s.reported_at = now;
  s.reported_shown = shown;
  s.reported_decoded = decoded;
  s.reported_bytes = bytes;
  s.reported_decode = decode;
  s.reported_layout = layout;
  s.reported_draw = s.draw_us;
  s.reported_latency = s.latency_us;
}

void tick(const std::function<void(Handle, Event)> &tell) {
  const uint32_t now = esphome::millis();
  const int turn = turn_now();
  for (int slot = 0; slot < MAX_STREAMS; ++slot) {
    Stream *s = streams[slot];
    if (!s) continue;
    if (s->done.load(std::memory_order_acquire)) {
      if (s->joinable) pthread_join(s->worker, nullptr);
      report(slot, *s, now, true);
      const bool turned = s->turn != turn, ended = s->stopping && !s->failed;
      const bool was_armed = s->armed;
      s->armed = false;
      streams[slot] = nullptr;
      if (was_armed) invalidate(lv_rect(s->area));
      // A full view's stream gone for good: LVGL draws the whole screen once more (as live_view.cpp).
      if (!s->look.tile) {
        const lv_area_t whole = {0, 0, lv_display_get_horizontal_resolution(lv_display_get_default()) - 1,
                                 lv_display_get_vertical_resolution(lv_display_get_default()) - 1};
        invalidate(whole);
      }
      delete s;
      unwatch_lvgl_when_alone();
      tell(slot, turned ? Event::TURNED : ended ? Event::ENDED : Event::FAILED);
      continue;
    }
    // Its picture lies elsewhere now, or at another size: LVGL draws where it lay again (but where it lies now).
    if (s->armed && !(s->spot == s->spot_told)) {
      if (!s->spot_told.empty()) invalidate(lv_rect(s->spot_told));
      s->spot_told = s->spot;
    }
    // The screen turned (a setting): the place of this stream is gone; its owner asks again for its new shape.
    if (s->turn != turn && !s->stopping) close(slot);
    if (now - s->reported_at >= REPORT_MS) report(slot, *s, now, false);
    if (!s->told_first && s->shown > 0) {
      s->told_first = true;
      ESP_LOGI(TAG,
               "stream %d: first picture on the screen %u ms after it started (connected after %u, the add-on answered "
               "after %u, its first bytes after %u): %ux%u, %u bytes, decoded at %u/8",
               slot, (unsigned) (now - s->started_at), (unsigned) s->connected_ms.load(), (unsigned) s->answered_ms.load(),
               (unsigned) s->first_bytes_ms.load(), (unsigned) s->first_w.load(), (unsigned) s->first_h.load(),
               (unsigned) s->first_size.load(), (unsigned) s->first_eighths.load());
      tell(slot, Event::FIRST);
    }
    if (s->told_first && !s->told_live && s->live.load(std::memory_order_acquire)) {
      s->told_live = true;
      tell(slot, Event::LIVE);
    }
  }
}

}  // namespace live_view
#endif
