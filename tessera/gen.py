#!/usr/bin/env python3
"""Write the ESPHome configuration of Tessera for an xx50 board (host platform).

    gen.py <config-dir> [board]

<board> is tss752 (default) or tsw1050: the name of a file in tessera/boards/.

<config-dir> holds the Tessera tree in tessera/ (build.sh puts it there) and
gets the generated files:

  <board>-host.yaml       the configuration that ESPHome compiles
  host/packages/...       the host copy of packages/core.yaml and of the board
                          chain (the board file and the files it includes)
  host/chain.txt          the files of the chain and what the rewrite removed

The program has no value of one panel: the names, the MAC and the API key come
from the service at run time (tsx_runtime).

The rewrite uses the functions of tools/render/host.py of the Tessera tree
(the host build of Tessera itself), so it follows the pinned commit. The
differences to that host build: the display is tsx_drm and the touchscreen
tsx_evdev (tsx-hw.yaml), the clock stays the Home Assistant time, there is no
headless boot step and no render actions, the sensor "IP address" gives
the IPv4 address of the default route, and the live camera view works
(live_view_host.cpp goes into components/smart_display/).
Run it with the python of the ESPHome venv (PyYAML), with -I.
"""
import re
import shutil
import sys
from pathlib import Path

BOARDS = ('tss752', 'tsw1050')
# The fallback identity. The service
# tsx-panel-app gives the program the real name, friendly name and MAC of the
# panel at start (tsx_runtime, host-mac.patch).
NAME = 'tsx-xx50-panel'
FRIENDLY_NAME = 'xx50 panel'
MAC = '02:00:00:00:00:00'
HERE = Path(__file__).resolve().parent


def fail(what):
    raise SystemExit(f'gen.py: {what} changed shape in the Tessera tree; update tessera/gen.py')


def core(host, tree):
    """packages/core.yaml without the ESP32 parts (debug, Wi-Fi) and with a real IP sensor."""
    text = (tree / 'packages' / 'core.yaml').read_text()
    text, removed = host.drop_blocks(text, 'debug')
    if len(removed) != 1:
        fail('debug: of packages/core.yaml')
    text, removed = host.drop_blocks(text, 'wifi')
    if len(removed) != 1:
        fail('wifi: of packages/core.yaml')
    text = host.drop_items(text, 'sensor', lambda item: re.match(r'  - platform: (debug|wifi_signal)\b', item))
    # The two PSRAM sensors read 0 on the host. tsx-hw.yaml has the memory
    # sensors of the panel instead.
    before = text
    text = host.drop_items(text, 'sensor', lambda item: re.search(r'(?m)^    id: psram_(free|largest)$', item))
    if text.count('id: psram_') != before.count('id: psram_') - 2:
        fail('the PSRAM sensors of packages/core.yaml')
    # The add-on reads "IP address" to find the screen: the address of the
    # interface with the default route, as on a board with Wi-Fi.
    text, n = re.subn(r'(?m)^  - platform: wifi_info\n(?:    #[^\n]*\n)*    ip_address:\n(?:      #[^\n]*\n)*'
                      r'      id: (\w+)\n      name: "IP address"\n      entity_category: diagnostic\n',
                      lambda m: f'  - platform: template\n    id: {m.group(1)}\n    name: "IP address"\n'
                                f'    entity_category: diagnostic\n'
                                f"    lambda: 'return {{tsx_tessera::default_ipv4()}};'\n"
                                f'    update_interval: 60s\n', text)
    if n != 1:
        fail('the wifi_info IP sensor of packages/core.yaml')
    if not re.search(r'(?m)^time:\n  - platform: homeassistant\n', text):
        fail('the homeassistant time of packages/core.yaml')
    # Two places write the name of the build into the program. The names come
    # from the service at run time (tsx_runtime), so they read the names of the
    # application.
    text, n = re.subn(r'std::string\("\$\{DEVICE_FRIENDLY_NAME\}"\)', 'esphome::App.get_friendly_name().str()', text)
    if n != 1:
        fail('settings_screen::name_text of packages/core.yaml')
    text, n = re.subn(r'return \{"\$\{DEVICE_NAME\}"\};', 'return {esphome::App.get_name().str()};', text)
    if n != 1:
        fail('the sensor "Device name" of packages/core.yaml')
    return host.host_common(text)


def main():
    if len(sys.argv) not in (2, 3):
        raise SystemExit(__doc__)
    BOARD = sys.argv[2] if len(sys.argv) == 3 else 'tss752'
    if BOARD not in BOARDS:
        raise SystemExit(f'gen.py: the board is {" or ".join(BOARDS)}, not {BOARD}')
    conf = Path(sys.argv[1]).resolve()
    tree = conf / 'tessera'
    sys.path.insert(0, str(tree / 'tools' / 'render'))
    import host  # noqa: E402  (tools/render/host.py of the Tessera tree)

    board = tree / 'packages' / 'boards' / f'{BOARD}.yaml'
    shutil.copyfile(HERE / 'boards' / f'{BOARD}.yaml', board)
    # The live camera view of the host program (live_view_host.cpp). patches/0001-live-view-host.patch keeps the P4
    # code of live_view.cpp out of a host build and turns this file on.
    smart = tree / 'components' / 'smart_display'
    if 'defined(USE_ESP32)' not in (smart / 'live_view.cpp').read_text():
        raise SystemExit('gen.py: components/smart_display/live_view.cpp has no patches/0001-live-view-host.patch')
    shutil.copyfile(HERE / 'live_view_host.cpp', smart / 'live_view_host.cpp')
    out = conf / 'host'
    shutil.rmtree(out, ignore_errors=True)
    mirror = out / 'packages'
    mirror.mkdir(parents=True)
    chain = host.Chain()
    host.walk(tree, board, mirror, chain)
    # tsx-hw.yaml gives these ids. Another one means a new hardware part.
    extra = set(chain.outputs) - {'gpio_backlight_pwm'}
    extra |= set(chain.displays) - {'my_display'}
    extra |= set(chain.touches) - {'ts_touch'}
    if extra:
        raise SystemExit(f'gen.py: the chain removed hardware with the ids {sorted(extra)}; add them to tsx-hw.yaml')
    (mirror / 'core.yaml').write_text(core(host, tree))
    (out / 'chain.txt').write_text('\n'.join([str(f) for f in chain.files] + [''] + chain.notes) + '\n')
    shutil.copyfile(HERE / 'tsx-hw.yaml', conf / 'tsx-hw.yaml')
    shutil.copyfile(HERE / 'tsx_tessera.h', conf / 'tsx_tessera.h')
    (conf / f'{BOARD}-host.yaml').write_text(f'''# Tessera for the board {BOARD} on the ESPHome host platform (tessera/gen.py).
substitutions:
  FONT_DIR: "tessera/fonts"
  DEVICE_NAME: "{NAME}"
  DEVICE_FRIENDLY_NAME: "{FRIENDLY_NAME}"

packages:
  core: !include host/packages/core.yaml
  board: !include host/packages/boards/{BOARD}.yaml
  tsx_hw: !include tsx-hw.yaml

external_components:
  - source:
      type: local
      path: tessera/components
    components: [smart_display]
  - source:
      type: local
      path: tsx-panel-app/components
    components: [tsx_runtime, tsx_drm, tsx_evdev, tsx_leds]

host:
  mac_address: "{MAC}"

api:
  # The default port, 6053. The host program exits at a reboot: no restart
  # without Home Assistant.
  reboot_timeout: 0s
  encryption:
    # A placeholder, not a secret. It makes ESPHome build the encrypted API
    # with no plaintext fallback. tsx_runtime replaces it at start with the key
    # of the panel (/run/tsx/esphome.key).
    key: "dHN4LXBhbmVsLWFwcCBydW4tdGltZSBrZXkgc2xvdCE="
''')
    print(f'gen.py: {conf / f"{BOARD}-host.yaml"} ({len(chain.files)} files in the chain)')
    for note in chain.notes:
        print(f'   {note}')


if __name__ == '__main__':
    main()
