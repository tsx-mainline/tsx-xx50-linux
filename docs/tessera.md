# The panel app: Tessera

[Tessera](https://github.com/MaxGramser/homeassistant_espscreen) (formerly
"ESP Screens") is the panel app of the xx50 panels. It is a touch-screen
firmware for Home Assistant. It is an ESPHome configuration with LVGL and the
C++ component `smart_display`. A Home Assistant add-on of the same project
sends the layout and the entity states to the screen.

The folder `tessera/` builds Tessera as an ESPHome host program for the
TSS-752 (800x480) and the TSW-1050 (1280x800). One program is built for each
board, because the glass is fixed at build time ([Boards](#boards)). The program draws on the display with `tsx_drm` and reads the
touch with `tsx_evdev` of tsx-linux-common (see `docs/panel-accel.md` of
tsx-linux-common). The package tsx-xx50-panel-app has this program, and the
service `tsx-panel-app` runs it.

## Licence

Tessera is AGPL-3.0-or-later ("version 3 of the License or, at your option,
any later version", `NOTICE` of Tessera). The program contains Tessera, the
C++ code of ESPHome (GPL-3.0-or-later) and LVGL (MIT). The program as a
whole is AGPL-3.0-or-later. The fonts in the program keep their own licences:
Roboto and Montserrat are SIL OFL 1.1, and Material Design Icons are
Apache-2.0.

The source archive of a release for a board,
`tsx-xx50-panel-app-<board>-src-<version>.tar.gz`, has the corresponding
source of the program:

- The generated C++ project and `compile.sh`.
- `LICENSE` and `NOTICE` of Tessera.
- `BUILDINFO`: the versions and the commits of tsx-xx50-linux,
  tsx-linux-common and Tessera, and the sha256 of the program.
- `source/tessera-<commit>.tar.gz`: Tessera at the pinned commit.
- `source/tsx-xx50-tessera-files.tar.gz`: the folder `tessera/` of this
  repository (the patches, the configuration, the host code and the build
  scripts).

The package tsx-xx50-panel-app installs `LICENSE` and `NOTICE` in
`/usr/share/licenses/tsx-xx50-panel-app`. A user who talks to the program
over the network can get the source from the release of the same version.
The release is on the page of this repository.

## Files

| File | Purpose |
|---|---|
| `tessera/build.sh` | Gets Tessera, writes the configuration, generates and compiles the program. |
| `tessera/mksource.sh` | Packs the generated project and the source as the source archive of the package. |
| `tessera/compile.sh` | Compiles a generated project with PlatformIO. The package build uses it. |
| `tessera/gen.py` | Writes the ESPHome configuration of one board from the Tessera tree. |
| `tessera/generate.py` | Writes the C++ project of that configuration, with `platformio.ini` (see "Build"). |
| `tessera/bump.sh` | Moves `build.sh` to another Tessera tag (see "Version"). |
| `tessera/esphome-patches/` | Patches to the ESPHome core of the generated project, applied in name order. `host-mac.patch` reads the MAC from the environment. `host-prefs-safe.patch` keeps the settings file safe from a power cut (see "Settings on the panel"). |
| `tessera/boards/tss752.yaml`, `tessera/boards/tsw1050.yaml` | The Tessera board files: the glass, the grid, the limits and the light bars of one board. |
| `tessera/tsx-hw.yaml` | The display, the touchscreen, the backlight, the keys, the light bars and the link to the other services of the panel. |
| `tessera/tsx_tessera.h` | The helpers of `tsx-hw.yaml`: the backlight write, the memory figures, the state files and the control folder. |
| `tessera/live_view_host.cpp` | The live camera view of the program (see "Live camera view"). |
| `tessera/patches/` | Patches to Tessera, applied in name order. `0001-live-view-host.patch` turns on the live camera view. |
| `tessera/send-layout.py` | A test tool. It sends a demo layout to the running program. |

`gen.py` uses the functions of `tools/render/host.py` of the Tessera tree.
That file is the host build of Tessera itself. `gen.py` removes these parts
of the Tessera packages:

- The ESP32 hardware blocks and the board output blocks. `tsx-hw.yaml`
  gives the ids `my_display`, `ts_touch` and `gpio_backlight_pwm`.
- The `debug` component and its heap sensor.
- The two PSRAM sensors. They read 0 on the host.
- The `wifi` block and the Wi-Fi signal sensor.

`gen.py` replaces the Wi-Fi IP sensor with a template sensor. The time
stays `platform: homeassistant`. It also copies `live_view_host.cpp` into
`components/smart_display/` of the Tessera tree.

## Identity and API key

The program has no value of one panel. It is the same program for every xx50
panel. The service `tsx-panel-app` gives the values at each start (see
`docs/panel-app.md` of tsx-linux-common, "Identity and API key"):

| Value | Source | Fallback in the program |
|---|---|---|
| Device name | `TSX_PANEL_APP_NAME` | `tsx-xx50-panel` |
| Friendly name | `TSX_PANEL_APP_FRIENDLY_NAME` | `xx50 panel` |
| MAC | `TSX_PANEL_APP_MAC` (`tessera/esphome-patches/host-mac.patch`) | `02:00:00:00:00:00` |
| API key | the file `/run/tsx/esphome.key` (the component `tsx_runtime`) | none: the program makes a random key, and no client can connect |
| API port | 6053 | 6053 |

`gen.py` writes a placeholder key in `api:`. It is not a secret. It makes
ESPHome build the encrypted API, and `tsx_runtime` replaces it at start.
The program reads the key file again every 5 seconds. Do not add an
`!secret` or a key to the configuration. The sensor "Device name" and the
name on the settings page of the screen show the name from the service.

The service runs the program as the user `tsx-panel-app`, because the program
has the text `TSX_PANEL_APP_OUT_DIR`. That user is in the groups `video`,
`input` and `audio`.

## Boards

`tsx-hw.yaml` is one file for both boards. A board file in `tessera/boards/`
holds what differs:

| | TSS-752 (`tss752.yaml`) | TSW-1050 (`tsw1050.yaml`) |
|---|---|---|
| Glass | 800x480, 133 dpi | 1280x800, 149 dpi |
| Grid | 3 x 3 (portrait 1 x 5) | 5 x 5 (portrait 4 x 6) |
| `BOARD_ID` | `waveshare7` | `jc8012p4a1` |
| Touch | FT5x06 | eGalax |
| Light bars | two, shown in Home Assistant | none, hidden (`LIGHT_BARS_INTERNAL`) |

The touch device is `/dev/input/tsx-touch` on both boards. The udev rule
`60-tsx-xx50-touch.rules` makes the link. The light bars are the links
`/run/tsx/leds/lightbar-left` and `-right`, which `tsx-hw` makes at boot (a
placeholder on the TSW-1050). The program of a board has the name
`tsx-panel-app-<board>`. `panel-app-board.conf` starts the one that matches
`TSX_BOARD_ID` of `board.sh`.

The grid of the TSW-1050 and its `BOARD_ID` are the values of the Tessera
board with the same glass. The program is tested on a TSW-1050: the first
frame and the touch input. The pairing with Home Assistant is not checked.

## Keys and light bars

`tsx-hw.yaml` adds the front-panel keys and the light bars.

The light bars of the TSS-752 are the lights "Light bar left" and "Light bar
right" in Home Assistant (component `tsx_leds`). They are off after each
start. The TSW-1050 has no light bars: the lights exist in the program, but
Home Assistant does not show them.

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

## Backlight

The program writes the backlight level to
`/sys/class/backlight/<first>/brightness`. Tessera fades the light with
many small steps, for example from full to the standby level in about 1.2
seconds.

The LED driver of the TSW-1050 dims the light for a moment after each lower
level. A fade of many small steps thus flickers. On the TSW-1050, a lower
level waits until 250 ms passed since the last write. A fade down then goes
in a few larger steps. A higher level is written at once, so the screen
wakes without a delay. The TSS-752 writes every level.

The board file sets the time (`BACKLIGHT_STEP_MS`, 0 writes every level).
The variable `TSX_BACKLIGHT_STEP_MS` (0 to 10000) overrides it, for a test.

## Settings on the panel

The program keeps the settings of the screen (dark mode, brightness,
standby, swipes, rotation, the grid and the others) in
`/var/lib/tsx/panel-app/app/<name>.prefs`. The settings come from the
settings page of the screen or from the entities in Home Assistant.

ESPHome writes this file about once a minute. Without a patch, ESPHome
truncates the file and writes it again, also when no setting changed. A power
cut at that time leaves the file empty, and the panel then starts with the
default settings (for example light mode). `host-prefs-safe.patch` changes
this:

- When no setting changed, the program does not write the file.
- A change goes to `<name>.prefs.tmp`. The program flushes it to the flash
  (fsync) and renames it over the old file. After a power cut the file holds
  the old settings or the new settings, never nothing.

A change of a setting thus survives a power cut that comes 1 minute or more
after the change.

## Page swipes

Page swipes work only when the setting "Swipe between pages" is on. Tessera
turns it off for a new screen. With the setting off, the screen also ignores
the swipe down from the top (settings page) and the swipe up from the bottom
(page 1).

A page swipe must start near the left or right edge of the screen and move
in by 31 px (about 6 mm). A swipe in the middle of the screen does nothing.
Tessera uses an edge band of about 5 mm. The TSS-752 has a bezel, and the
first touch report of a quick finger is 30 to 45 px in from the edge. Thus
the board files set the band to 64 px (about 12 mm).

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

## What other services see

Other services of the panel read three state files of the panel app and send
it commands. Tessera does not do this by itself. `tsx-hw.yaml` and `tsx_tessera.h`
do the cheap parts, so that the services stay correct. Every 500 ms the
program reads the control folder and writes the state files when they change.

| Consumer | What it uses | With Tessera |
|---|---|---|
| tsx-autoupdate, install time | `/run/tsx-idled.state` | Replaced. The program writes `blank` while the screen is in standby (auto standby or Sleep, at any standby level), else `on LEVEL`. An automatic install starts only in standby, when nobody uses the panel. The low standby and night levels of Tessera (20 % and 10 %) leave the glass black. |
| tsx-autoupdate, check after an update restart | `/run/tsx/panel-app.state` | Replaced. The program writes `pid`, `started`, `first_frame`, `ha_connected` and `ha`. `first_frame` is the time of the first 500 ms tick of the program, so it is a little later than the real first frame. |
| tsx-panelctl `has panel-app`, `get backlight-pct`, `dim-timeout`, `dim-level`, `lights`, `state` | `/run/tsx/panel-app/screen.state` | Replaced. The program writes `screen` (on, or off in standby), `backlight` (Normal brightness), `dim-timeout` (Standby after, 0 without auto standby), `dim-level` (Standby brightness, at least 1), `blank-timeout` (always 0) and `lights`. |
| tsx-panelctl `send blank`, `brightness-pct`, `lights` (the setup page, scripts) | `/run/tsx/panel-app/control.d` | Replaced. `screen off` presses Sleep, `screen on` presses Wake, `backlight P` sets Normal brightness (at least 5 %), `lights` sets both light bars. |
| tsx-config `DIM_TIMEOUT`, `DIM_LEVEL`, `BLANK_TIMEOUT` | `/run/tsx/panel-app/dim-timeout` and the other value files | Lost. The program does not read them. Tessera keeps its own settings: the Home Assistant entities "Standby after" and "Standby brightness", and its settings page. The values of the setup page have no effect. |
| Layout editor of the setup page (`panel_layout.py`), `tsx-layout-check`, `/var/lib/tsx/panel-layout.json`, `/etc/tsx/panel-layout.json` | `/run/tsx/panel-app/app/entities.json` and the layout file | Lost. The program does not write `entities.json` and does not read a layout file. The add-on of Tessera sends the layout. The actions `set_layout` and `get_layout` and the sensor "Layout hash" do not exist. |
| Home Assistant update entities (Update, Restart required, Restart, Update mode, Automatic restart) | `/run/tsx/update.state`, the FIFO of tsx-panelctl | Lost. Tessera has no such entities. The updates themselves still run (`UPDATE_MODE` of `panel.conf`, `tsx-autoupdate status`, the setup page). Install an update from the setup page or with `tsx-autoupdate now`. |
| Volume entity and the volume slider of the overlay | the sound card, the FIFO of tsx-panelctl | Lost. Tessera has no volume entity. `tsx-panelctl send volume N` and the setup page still set the volume of the panel. |
| Setup banner | `/run/tsx-setup/screen.json` | Replaced. While the pairing code works, the program shows a blue bar at the top of the screen: `Setup: http://ADDRESS:PORT/setup    Code: CODE`. It checks the file every 2 seconds and hides the bar when the file is older than 30 seconds. The bar takes no touch. The power key opens the settings page of Tessera, not the setup window. Open the setup window with `tsx-config setup` over ssh. |
| Sensor "Last boot", CPU boost (`CPUFREQ_BOOST_MS`), CPU at the lowest point with a dark screen | the program | Lost. Tessera has no such function. The governor `ondemand` of `tsx-cpufreq` still works. |
| The `snapshot` test aid | `touch /run/tsx/panel-app/app/snapshot` | Works. The program writes a BMP file in `$ESPHOME_SNAPSHOT_DIR` within 2 seconds. |

The program does not use the FIFO of tsx-panelctl. It sends no command to it.
The restart button of ESPHome stops the program, and the service starts it
again after 5 seconds.

## Version

`tessera/build.sh` pins these values:

| Item | Value |
|---|---|
| Tessera tag | `screens-v0.4.123` |
| Tessera commit | `3ae067a27fa4fc932e00845476a20de43272199c` |
| Firmware version (`SCREEN_FIRMWARE_VERSION`) | 0.77.0 |
| ESPHome | 2026.11.1 |
| LVGL | 9.6.0 |

The Tessera add-on 0.4.123 expects the firmware 0.77.0 for the boards
`waveshare7` (TSS-752) and `jc8012p4a1` (TSW-1050). Tessera builds a screen
with the ESPHome of its add-on only (2026.11), so `ESPHOME_VERSION` moves
with the tag.

To move to another tag, run `tessera/bump.sh <tag>`. The script reads the
commit of the tag from the Tessera repository, writes both values into
`build.sh` and prints the old and the new values. `tessera/bump.sh --list`
prints the highest `screens-v*` tag. Then build both boards, run the tests
and update this table.

The workflow `tessera-watch.yml` does the first step every day. It opens a
pull request with the new pin when Tessera has a newer tag
([build.md](build.md), "Tessera watch"). The pull request does not read the
changes of Tessera: a person does that before the merge.

## Build

Requirements: the same as for the other builds ([build.md](build.md)),
tsx-linux-common at the tag of `COMMON_REF`, and docker for the armv7 Alpine
container.

1. Make a work folder.
2. Build:
   `TSX_COMMON=../tsx-linux-common tessera/build.sh <work-dir>`
3. To make the source archive, run:
   `TSX_COMMON=../tsx-linux-common tessera/mksource.sh <work-dir> <out-dir> <version>`

The program is `<work-dir>/tsx-panel-app`, stripped. Set `ESPHOME_VENV`
to use an ESPHome venv that you have. The program has no secret, so the
program and the archive can be public.

The package build compiles the archive with `compile.sh`. To test the
archive, unpack it in an empty folder and run `sh compile.sh . /tmp/out` in
the armv7 build container. The container needs `build-base`, `libdrm-dev`,
`libjpeg-turbo-dev` and PlatformIO.

## Run

The package tsx-xx50-panel-app puts the program at
`/usr/local/bin/tsx-panel-app`. The service runs it:

- `rc-service tsx-panel-app status | restart | stop`
- the log: `/var/log/tsx-panel-app.log`

To test a program that you built, stop the service, copy the program to
`/usr/local/bin/tsx-panel-app` (keep the old file) and start the service.

To get a picture of the screen, as root, touch the file
`/run/tsx/panel-app/app/snapshot`. In 2 seconds or less, the program removes
the file and writes the screen as a BMP file in `/tmp/panel-app-snapshots`.

The program uses these parts of the panel:

| Part | Value |
|---|---|
| Display | The first `/dev/dri/card*` with a connected output (`/dev/dri/card0`). |
| Touch | The input device with `ft5x06` in its name. |
| Backlight | `$TSX_BACKLIGHT`, else the first folder in `/sys/class/backlight`. |
| Preferences | `$ESPHOME_PREFDIR/<device name>.prefs`. |

## Live camera view

The Tessera firmware has a live camera view only for the ESP32-P4 and
ESP32-S3 boards.
The program has its own live view in `tessera/live_view_host.cpp`. The
patch `patches/0001-live-view-host.patch` keeps the P4 code out of the
host build, turns on the live view and links libjpeg-turbo. The program
streams up to 4 pictures at once. A tile shows the loader of Tessera while
the app sends only still pictures. The program has no sound and no camera of
its own.

In its hello, the program tells the add-on that it has the feature `live`.
Then the editor offers the pace "Live" for the camera tiles of this screen.
For this screen, Live is also the default pace of a camera tile.

A camera can be live in two places:

- Full screen: the picture fills the area below the top bar (800x421 on the
  TSS-752).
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

1. Set the API encryption key on the setup page ("Make a new key", then
   copy the key).
2. Add the ESPHome integration with the address of the panel and port
   6053.
3. Give the API key.
4. Install the Tessera add-on, and let it manage the screen.

The panel announces the API over mDNS (`_esphomelib._tcp`, port 6053).
The host build of ESPHome has no mDNS of its own. So the service
`tsx-panel-app` makes `avahi-daemon` announce it (the board file sets
`PANEL_APP_MDNS=yes`, and the profile `tessera` has the package `avahi`).
The `mac` record is the MAC of the panel app (the unique id of the device in
Home Assistant). When the panel gets a new address from DHCP, Home Assistant
finds the announcement, sees the MAC of an entry that it already has, and
changes the host of that entry. The entry then needs no manual change. A
new panel on the network also shows up in Home Assistant as a discovered
device. See `docs/panel-app.md` of tsx-linux-common, "mDNS announcement",
for the records and the limits.

Home Assistant keeps a dead connection to the old address for about 90 s
and ignores an announcement in that time. So the service announces again
while the program has no Home Assistant connection: `crond` runs
`tsx-panel-app-run --mdns-refresh` each minute (a line of the service in
`/etc/crontabs/root`). The announcement repeats at 2, 4 and 8 minutes, then
every 15 minutes. A panel is thus found again within a few minutes after an
address change.

mDNS does not cross a router. The panel and Home Assistant must be on one
network, or an mDNS reflector must connect the two networks. Without it,
Home Assistant does not see the announcement, and a change of the address
needs a manual change of the host in the entry. To check from a Linux host
on the same network: `avahi-browse -rt _esphomelib._tcp`.

The device name is the host name of the panel in lowercase, for example
`tss-752-00005e00532a`. The service writes it at the first start to
`/var/lib/tsx/panel-app.conf`. The action of the screen is
`esphome.<device name>_screen_message`.

The Tessera add-on finds a screen through these entities: the text "Tile
settings" and the text sensors "Device name", "Screen firmware", "Screen
board", "Screen layout", "Screen features" and "IP address". The host build
keeps them all, and keeps the action `screen_message` with an optional
response.

- "Screen board" is `waveshare7` on the TSS-752 (the Waveshare
  ESP32-S3-Touch-LCD-7) and `jc8012p4a1` on the TSW-1050. The
  add-on knows only the boards of its own catalogue. It shows an unknown
  board as the CYD (2.8 inch) and gives it no camera tiles. The Waveshare
  7-inch board has the same glass as the TSS-752: 800x480 at 133 dpi. The
  editor thus shows that board name.
- "Screen layout" gives the canvas of the board (800x480 or 1280x800, landscape), the grid in use
  and the density, for example `800x480 3x3 133dpi standard`.
- "IP address" gives the IPv4 address of the interface with the default
  route.

The Tessera add-on must never build or update this screen. The add-on
builds ESP32 firmware, and the program has no OTA. Do not put an ESPHome
YAML file with the name of the panel in the ESPHome folder of Home
Assistant (`/config/esphome`). An update of the program is an update of the
package tsx-xx50-panel-app.

## Test tool: demo layout

`tessera/send-layout.py` sends a layout with a clock, a weather card, a
sensor value and a sensor history graph. The states are demo values. No
tile of the layout operates a device. Use it only on a panel that the
add-on does not manage. The add-on sends its own layout again after some
minutes.

```
python3 tessera/send-layout.py --tessera <work-dir>/config/tessera \
    --host <panel address> --key-file <file with the API key>
```

The key file has the key as in `/run/tsx/esphome.key` on the panel. The
script needs aioesphomeapi. It uses the message code of the Tessera
add-on in `screen_manager/app` of the Tessera tree. The `--dry-run` option
makes the messages and does not connect.

## What does not work

- OTA updates. The package tsx-xx50-panel-app updates the program.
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
- The functions that "What other services see" lists as lost.
