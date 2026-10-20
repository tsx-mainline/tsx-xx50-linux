# Tessera on the TSS-752

Status: trial. The build is not a part of the card image or of a release.

[Tessera](https://github.com/MaxGramser/homeassistant_espscreen) (formerly
"ESP Screens") is a touch-screen firmware for Home Assistant. It is an
ESPHome configuration with LVGL and the C++ component `smart_display`. A
Home Assistant add-on of the same project sends the layout and the entity
states to the screen.

The folder `tessera/` builds Tessera as an ESPHome host program for the
TSS-752. The program draws on the display with `tsx_drm` and reads the
touch with `tsx_evdev` of tsx-linux-common (see `docs/panel-accel.md` of
tsx-linux-common). It does not replace the panel app. It runs instead of
it, for a test.

## Licence

Tessera is AGPL-3.0. The program that `tessera/build.sh` makes contains
Tessera, so the program is AGPL-3.0. If you give the program to another
person, also give the source: the Tessera tag, the files of `tessera/` and
the patches. This repository does not contain Tessera source.
`tessera/build.sh` gets it from GitHub at each build.

## Files

| File | Purpose |
|---|---|
| `tessera/build.sh` | Gets Tessera, writes the configuration, generates and compiles the program. |
| `tessera/gen.py` | Writes the ESPHome configuration from the Tessera tree. |
| `tessera/tss752.yaml` | The Tessera board file of the TSS-752 (`BOARD_ID` `tss752`). |
| `tessera/tsx-hw.yaml` | The display, the touchscreen and the backlight output. |
| `tessera/tsx_tessera.h` | The backlight write and the IP address of the default route. |
| `tessera/live_view_host.cpp` | The live camera view of the program (see "Live camera view"). |
| `tessera/patches/` | Patches to Tessera, applied in name order. `0001-live-view-host.patch` turns on the live camera view. |
| `tessera/send-layout.py` | Sends a demo layout to the running program. |

`gen.py` uses the functions of `tools/render/host.py` of the Tessera tree.
That file is the host build of Tessera itself. `gen.py` removes these parts
of the Tessera packages:

- The ESP32 hardware blocks and the board output blocks. `tsx-hw.yaml`
  gives the ids `my_display`, `ts_touch` and `gpio_backlight_pwm`.
- The `debug` component and its heap sensor.
- The two PSRAM sensors. They read 0 on the host.
- The `wifi` block and the Wi-Fi signal sensor.

`gen.py` also copies `live_view_host.cpp` into `components/smart_display/`
of the Tessera tree.

`gen.py` replaces the Wi-Fi IP sensor with a template sensor. The time
stays `platform: homeassistant`.

## Keys and light bars

`tsx-hw.yaml` adds the front-panel keys and the light bars of the TSS-752.
They work as in the panel app of this repository.

The light bars are the lights "Light bar left" and "Light bar right" in
Home Assistant (component `tsx_leds`). They are off after each start.

The five keys come from the same input device as the touch (KEY_F13 to
KEY_F17). Each key is an event entity in Home Assistant ("Key power", "Key
home", "Key lights", "Key up", "Key down"). The event types are "press"
and "long". A key does these things:

| Key | Short press |
|---|---|
| Power | Opens the settings page, or closes it |
| Home | Shows page 1 |
| Lights | Turns the light bars on or off |
| Up | Shows the previous page |
| Down | Shows the next page |

- A short press sends "press" when you release the key.
- A press that you hold for 0.8 seconds sends "long" and does no action.
- A press on a dark screen wakes the screen. It does no action and sends
  no event.

## Page swipes

Page swipes work only when the setting "Swipe between pages" is on. Tessera
turns it off for a new screen. With the setting off, the screen also ignores
the swipe down from the top (settings page) and the swipe up from the bottom
(page 1).

A page swipe must start near the left or right edge of the screen and move
in by 31 px (about 6 mm). A swipe in the middle of the screen does nothing.
Tessera uses an edge band of about 5 mm. The TSS-752 has a bezel, and the
first touch report of a quick finger is 30 to 45 px in from the edge. Thus
`tss752.yaml` sets the band to 64 px (about 12 mm).

## Memory

The firmware measures its free memory to make a budget for tiles. On an
ESP32 it reads the heap. The host build has no heap figure, so
`tsx-hw.yaml` gives the firmware the free memory of the panel
(MemAvailable). The program reports at most 8 MiB, because the add-on
ignores a memory figure of 16 MiB or more. The tiles of the TSS-752 use
less than 300 KiB, so 8 MiB is sufficient. The editor shows the memory
figure about two minutes after the program starts.

Two sensors in Home Assistant show the memory of the panel:

- "Memory used": the memory that the program uses (VmRSS), in MiB.
- "Memory available": the free memory of the panel (MemAvailable), in MiB.

Do not add an `on_boot` to `tsx-hw.yaml`. The `on_boot` of the Tessera
`core.yaml` is one mapping, not a list, so a second `on_boot` replaces it.
Then the firmware does not start its screen, and it refuses all tiles.

## Version

`tessera/build.sh` pins these values:

| Item | Value |
|---|---|
| Tessera tag | `screens-v0.4.89` |
| Tessera commit | `9f6ab3c68d420f454fb905466696063b1d789049` |
| Firmware version (`SCREEN_FIRMWARE_VERSION`) | 0.57.0 |
| ESPHome | 2026.9.1 |
| LVGL | 9.5.0 |

The Tessera add-on 0.4.89 expects the firmware 0.57.0. Change the tag and
the commit together, and make sure that the firmware version agrees with
the add-on.

## Build

Requirements: the same as for the panel app ([build.md](build.md)), and
tsx-linux-common at the tag of `COMMON_REF`.

1. Make a work folder.
2. Make the API key file in the work folder:
   `(umask 077; printf 'tessera_api_key: "%s"\n' "$(openssl rand -base64 32)" > <work-dir>/secrets.yaml)`
3. Build:
   `TSX_COMMON=../tsx-linux-common tessera/build.sh <work-dir>`

The program is `<work-dir>/tessera-tss752`, stripped. Set `ESPHOME_VENV`
to use an ESPHome venv that you have. Keep `secrets.yaml` only on the build
machine. The key is in the program, so keep the program private too.

## Run

The program needs the packages `libdrm`, `libjpeg-turbo` and `libstdc++`. It must be the
only program on the display, so stop the panel app first. Run it as root,
because it writes the backlight in sysfs.

1. Stop the panel app: `rc-service tsx-panel-app stop`
2. Start the program:
   `TSX_PANEL_APP_MAC=<mac> ESPHOME_PREFDIR=/tmp/tessera-prefs ./tessera-tss752`
3. To stop the program, push Ctrl-C.
4. Start the panel app again: `rc-service tsx-panel-app start`

To get a picture of the screen, set `ESPHOME_SNAPSHOT_DIR` (for example
`/tmp/tessera-snap`) when you start the program. Then, as root, touch the
file `/run/tsx/panel-app.snapshot`. In 2 seconds or less, the program
removes the file and writes the screen as a BMP file in that folder.

The program uses these parts of the panel:

| Part | Value |
|---|---|
| Display | The first `/dev/dri/card*` with a connected output (`/dev/dri/card0`). |
| Touch | The input device with `ft5x06` in its name. |
| Backlight | `$TSX_BACKLIGHT`, else the first folder in `/sys/class/backlight`. |
| API port | 6054. The panel app uses 6053. |
| MAC | `TSX_PANEL_APP_MAC`, else `02:00:00:00:00:50`. Use a MAC that is not the one of the panel app. |
| Preferences | `$ESPHOME_PREFDIR/tessera-tss752.prefs`, else `$HOME/.esphome/prefs/tessera-tss752.prefs`. |

The program does not restart itself. When ESPHome asks for a restart, for
example from the restart button in Home Assistant, the program stops.

## Live camera view

The Tessera firmware has a live camera view only for the ESP32-P4 boards.
The program has its own live view in `tessera/live_view_host.cpp`. The
patch `patches/0001-live-view-host.patch` keeps the P4 code out of the
host build, turns on the live view and links libjpeg-turbo.

In its hello, the program tells the add-on that it has the feature `live`.
Then the editor offers the pace "Live" for the camera tiles of this screen.
For this screen, Live is also the default pace of a camera tile.

A camera can be live in two places:

- Full screen: the picture fills the area below the top bar (800x421).
- On a camera tile with the pace Live: the picture fills the card. The
  program adds the rounded corners, the shade and the name of the tile.

The add-on sends a stream of JPEG pictures for each live camera. The
program does these steps for each stream:

1. A thread reads the pictures of the stream.
2. libjpeg-turbo decodes each picture to RGB565 near the size of its area.
   The decoder makes a small picture up to 2 times larger.
3. The thread scales the picture to its area (nearest pixel) and adds the
   look of the tile.
4. The main loop writes the newest picture into the screen copy of
   `tsx_drm`. The next page flip shows it.

When a new picture comes before the main loop wrote the last one, the new
picture replaces it. The log line of a stream counts these pictures. While
a stream shows pictures, LVGL does not draw in the area of the stream. The
stream stops when a card, an alert or the settings page comes over its
area.

Measured on the TSS-752 with a public traffic camera (320x240, 10 KB a
picture), full screen:

| Item | Value |
|---|---|
| Decode (to 560x420) | 13 to 27 ms |
| Scale to the area | 4 ms |
| Write into the screen copy | 2 ms |
| From the last byte of a picture to the screen copy | 20 to 33 ms |
| From the screen copy to the display | 17 ms or less (the next page flip) |
| First picture after the camera opens | 50 to 330 ms |
| CPU of the program | 5 % |

Limits:

- The firmware stops a stream that sends no data for 6 seconds. After
  three stops, the view shows a still every 4 seconds, as on a P4. Some
  cameras make a new picture only every 8 to 14 seconds. The add-on sends
  a picture only when the camera has a new one. Thus such a camera is live
  for about 18 seconds, and then it shows stills.
- The live view has no sound.

## Home Assistant

1. Add the ESPHome integration with the address of the panel and port
   6054.
2. Give the API key of `secrets.yaml`.

The device name is `tessera-tss752`. The action of the screen is
`esphome.tessera_tss752_screen_message`.

The Tessera add-on finds a screen through these entities: the text "Tile
settings" and the text sensors "Device name", "Screen firmware", "Screen
board", "Screen layout", "Screen features" and "IP address". The host build
keeps them all, and keeps the action `screen_message` with an optional
response.

- "Screen board" is `waveshare7`, the Waveshare ESP32-S3-Touch-LCD-7. The
  add-on knows only the boards of its own catalogue. It shows an unknown
  board as the CYD (2.8 inch) and gives it no camera tiles. The Waveshare
  7-inch board has the same glass as the TSS-752: 800x480 at 133 dpi. The
  editor thus shows that board name.
- "Screen layout" gives the canvas of 800x480 (landscape), the grid in use
  and the density, for example `800x480 3x3 133dpi standard`.
- "IP address" gives the IPv4 address of the interface with the default
  route.

The Tessera add-on must never build or update this screen. The add-on
builds ESP32 firmware, and the program has no OTA. Do not put an ESPHome
YAML file with the name `tessera-tss752` in the ESPHome folder of Home
Assistant (`/config/esphome`).

## Demo layout

`tessera/send-layout.py` sends a layout with a clock, a weather card, a
sensor value and a sensor history graph. The states are demo values. No
tile of the layout operates a device.

```
python3 tessera/send-layout.py --tessera <work-dir>/config/tessera \
    --host <panel address> --secrets <work-dir>/secrets.yaml
```

The script needs aioesphomeapi. It uses the message code of the Tessera
add-on in `screen_manager/app` of the Tessera tree. The `--dry-run` option
makes the messages and does not connect. When the Tessera add-on knows the
screen, it sends its own layout again after some minutes.

## What does not work

- OTA updates. Build a new program and copy it to the panel.
- Wi-Fi, the hotspot and the Wi-Fi signal sensor. The top bar shows a
  Wi-Fi link with a good signal at all times.
- The heap sensor (`debug`) and the PSRAM sensors. The memory sensors of
  the panel replace them (see "Memory").
- Sound. The board file has no audio feature.
- The touch calibration of Tessera. The touch range comes from the input
  device.
- Sound of a live camera. The program has no speaker for Tessera.
- A dark screen turns only the backlight off. The display output stays
  on.
