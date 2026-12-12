# xx50 hardware

This page lists the parts of the TSS-752 and how mainline Linux uses them.
The section "TSW-1050" at the end lists the parts of the TSW-1050.
The TSS-752 device tree is `imx53-crestron-tss752.dts` of the kernel branch
`tsx-xx50-lts`. Its comments tag each value as DECODED (read from the vendor
kernel), LIKELY, GUESS or TESTED.

## Parts

| Status | Meaning |
|---|---|
| Tested | Checked on the panel. |
| Implemented | The driver works and its registers are correct. A person did not check the result by eye or by ear. |
| Does not work | Linux cannot use the part. |

| Part | Linux | Status |
|---|---|---|
| SoC | NXP i.MX53, one Cortex-A8 core, 1 GiB RAM in two banks | Tested |
| Boot | Stock U-Boot 2009.08 or mainline U-Boot ([uboot.md](uboot.md)) on the SD card (eSDHC1) | Tested |
| Boot splash | Ramdisk `/init` and `tsx-splash` on `fb0`, `fbcon=map:1` | Tested |
| Ethernet | FEC in RMII mode, generic PHY at MDIO address 0, PHY reset GPIO7_6 | Tested, 100 Mbit |
| Display | 800x480 RGB666 panel on IPU DI0, `imx-drm`, connector `card0-DPI-1` | Tested |
| Backlight | PWM2, 20 kHz, inverted, `pwm-backlight` (0 to 255) | Tested |
| Touch | FT5x06 at I2C3 0x38, `edt-ft5x06`, interrupt GPIO3_4 falling edge | Tested |
| Touch keys | Key zones of the touch controller, `touch-overlay` | Tested |
| PMIC | DA9053 at I2C1 0x48, `da9052` (regulators, onkey, hwmon) | Tested |
| CPU frequency | `cpufreq-dt`, 167 MHz to 1 GHz | Tested |
| Light bars | Two TLC59116 at I2C1 0x60 and 0x61, `leds-tlc591xx` | Tested for red and green. Implemented for blue. |
| Audio playback | TLV320AIC3204 at I2C2 0x18, SSI2, `simple-audio-card` | Tested: the clocks, the rates and the amplifier enable are correct, and the speaker sound is clean by ear. |
| Audio capture | Digital (PDM) microphone on the codec, `ti,dmic-data-pin` of `tlv320aic32x4` | Tested at 16 kHz |
| GPU | Z430 (Adreno 200), `drm/msm` a2xx, render node `renderD128` | Tested |
| EEPROM | M24M01 at I2C2 0x54, `at24`, read only | Tested |
| Watchdog | WDOG1, `imx2-wdt`, busybox watchdog with 60 s | Tested |
| Back button | Hardware reset of the panel | Software cannot read it |

The panel has no USB port, no Wi-Fi, no Bluetooth, no camera, no presence
sensor and no ambient light sensor.

## Boot splash

The stock U-Boot shows the Crestron logo (mainline U-Boot shows nothing). Then the kernel starts, and the
display driver takes the screen. The ramdisk (`image/mkinitrd.sh`) draws the
splash of tsx-linux-common: Tux, the word mark and the status line
"starting". The kernel keeps its text console off the LCD (`fbcon=map:1`), so
nothing draws over the splash. The panel app sets the display mode with its
first frame, so no black frame shows between the splash and the cards.

| Step | Time after the kernel start |
|---|---|
| The display driver registers `fb0` | 1.3 s |
| The kernel starts `/init` of the ramdisk | 1.45 s |
| The splash is on `fb0` | 1.6 s |
| `/init` waits for a touch (the rescue trigger) | 1.7 to 3.2 s |
| `/init` starts `/sbin/init` of the root partition | 3.2 s |
| The panel app starts | about 20 s |
| The first frame of the panel app | 0.5 s after the start of the app |

The ramdisk is 107 KB of the 384 KiB slot: `/init` (static, with zlib,
83 KB), `tsx-splash` (static, 50 KB), the 800x480 frame and one font.
`/init` finds `root=PARTUUID=7458a050-02` by the disk id in the MBR, mounts
it as the kernel does, and starts `/sbin/init` there.

Text console in place of the splash: set `BOOT_VERBOSE=1` in `panel.conf`
(`tsx-config set BOOT_VERBOSE 1`, then `tsx-config apply`). `/init` then
gives the screen to the text console from the root mount on. The console
shows the kernel log and the OpenRC messages until the panel app starts.

If the root partition does not show up in 60 s, does not mount, or has no
`/sbin/init`, `/init` starts the rescue system of the rescue slot. Without a
rescue system, it shows the text console with the reason and stops. The
kernel then restarts the panel after 10 s, as it does without a ramdisk.
After two failed boots, U-Boot boots the golden slots, and `/init` starts the
rescue system (see [recovery.md](recovery.md)).

`/init` also starts the rescue system on a `RESCUE` file on TSXLOG,
`/etc/tsx/force-rescue` (`tsx-boot-rescue`) and a touch held for 3 s at the
splash. The FT5x06 driver resets the touch controller when it starts, at
about 1.1 s. The controller then ignores a finger that is already on the
screen. So `/init` shows `touch and hold for the rescue system` on the splash
and waits 1.5 s for a new touch (`EVIOCGKEY`, `BTN_TOUCH`, every 50 ms).
Each boot is 1.5 s longer for this wait. There is no wait with
`tsx.verbose` or without a touch screen. The program links zlib for the
rescue archive. The ramdisk is about 107 KB.

## Touch

The touch controller reports as "generic ft5x06" and gives no resolution.
The device tree sets the touch space of the vendor kernel:
`touchscreen-size-x = <1600>` and `touchscreen-size-y = <1024>`. The axes
have no swap and no inversion. The driver reports X from 0 to 1599 and Y
from 0 to 1023 for the 800x480 picture.

## Touch keys

The glass has five printed keys to the right of the picture. The keys are
not lit. They are zones of the touch controller. The `touch-overlay` node of
the touch controller holds the key zones of the vendor kernel. The driver
reports a touch in a key zone as a key event and a touch on the picture as a
touch event. It drops a touch outside the picture and the key zones. A touch
that starts on the picture never presses a key.

| Key | Symbol | Name | X | Y | Key code |
|---|---|---|---|---|---|
| 1 (top) | power | `power` | 1601..2047 | 28..126 | `KEY_F13` |
| 2 | home | `home` | 1601..2047 | 251..349 | `KEY_F14` |
| 3 | lights | `lights` | 1601..2047 | 472..570 | `KEY_F15` |
| 4 | up | `up` | 1601..2047 | 683..781 | `KEY_F16` |
| 5 (bottom) | down | `down` | 1601..2047 | 915..1013 | `KEY_F17` |

The names are the key names of `/etc/tsx/buttons-board.conf` and of the
panel app.

## Light bars

The panel has an RGB light bar on each side. Each bar has its own TLC59116
LED driver on I2C1: 0x60 drives the left bar and 0x61 drives the right bar.
Each bar has four RGB LEDs. The outputs 0 to 11 drive these LEDs in the
order green, blue, red for each LED. The outputs 12 to 15 have no LED. The
front keys have no LEDs.

The device tree gives one LED device for each output, for example
`red:lightbar-left-1`, and one multicolor LED device for each bar. Use the
multicolor devices. They set all four RGB LEDs of a bar to the same color.
While a multicolor device exists, the LED devices of its outputs are read
only.

| Device | Bar |
|---|---|
| `/sys/class/leds/rgb:lightbar-left` | left bar (TLC59116 at 0x60) |
| `/sys/class/leds/rgb:lightbar-right` | right bar (TLC59116 at 0x61) |

The panel app writes them through the links `/run/tsx/leds/lightbar-left`
and `lightbar-right` (`tsx-hw detect`).

`multi_index` shows the color of each of the 12 values in
`multi_intensity`: `green blue red` four times. `max_brightness` is 256.
To set a color, write 12 values to `multi_intensity`, then write
`brightness`. This example sets the left bar to red at a quarter of the full
level:

```sh
L=/sys/class/leds/rgb:lightbar-left
echo "0 0 256 0 0 256 0 0 256 0 0 256" > $L/multi_intensity
echo 64 > $L/brightness
```

Red and green are checked on the panel by eye. Blue has the correct
register values, but nobody has checked it by eye.

Write `0` to `brightness` to turn the bar off. The bars are off after the
start. The panel app shows the bars in Home Assistant as "Light bar left"
and "Light bar right".

## Audio

The panel has a TLV320AIC3204 codec at I2C2 0x18 and a speaker amplifier on
the line outputs (LOL and LOR) of the codec. The sound card is
`tss752-aic3204` (`simple-audio-card`).

| Part | Value |
|---|---|
| CPU side | SSI2. The AUDMUX connects internal port 2 to external port 5 (the AUD5 pads). |
| Format | I2S. The codec makes the bit clock and the frame clock. |
| MCLK | CCM SSI_EXT1 on the GPIO_0 pad, 24 MHz from the 24 MHz oscillator |
| Codec reset | GPIO2_10, active low. The codec driver releases it at the start. |
| Amplifier enable | GPIO1_4, high = on. The amplifier is on only while a stream plays. The reset value of the pad is a pull-up. The device tree sets a pull-down early in the boot. |
| DMA | SDMA with the scripts in the SDMA ROM. The SDMA firmware file is not necessary. |

The kernel branch has a fix in `clk-imx5.c` for this clock path: the parent
list of `ssi_apm` names `lp_apm` correctly. Without it, the kernel cannot
select the 24 MHz oscillator for MCLK.

The codec starts with the line outputs off. The board service `tsx-audio`
sets the path at boot: the DAC to the line out mixers, the line out driver
on, the line out gain 0 dB and the DAC level -6 dB. The vendor firmware sets
the line output gain to +20 dB. The volume of the panel is the softvol
`Master` of `/etc/asound.conf`. See "Audio and volume" in
[userland.md](userland.md).

The playback rates 8, 16, 44.1 and 48 kHz play at the correct speed. A
tone at a low level is clean by ear.

### Speaker pops

The kernel turns the speaker path on at the first sound and off 5 s after
the last sound (`pmdown_time`). At each power up, the line outputs of the
codec move to their common mode voltage. If the amplifier is on during this
step, the speaker pops. These steps prevent the pops:

| Step | Where |
|---|---|
| The amplifier turns on 100 ms after the line outputs (`enable-delay-ms` of `simple-audio-amplifier`) | Kernel device tree |
| The enable pad has a pull-down from early in the boot, so the amplifier is off while the codec driver resets the codec | Kernel device tree |
| The amplifier driver loads before the codec driver | `/etc/modprobe.d/tsx-xx50-audio.conf` |
| Optional: the path stays on after the first sound (`PMDOWN_MS=-1`) | `/etc/tsx/audio.conf` |

Recordings with the panel microphone (silence played, 16 kHz, the part
above 1 kHz):

| Test | Peak |
|---|---|
| Power up, no delay | -43 dBFS in each run |
| Power up, line out driver muted | -43 dBFS (the step of the output voltage, not the audio data) |
| Power up, 100 ms delay | about -63 dBFS, a small click of the amplifier itself |
| Power up, 300 ms delay | no less than 100 ms |
| Stream start with the path already on | no pop |
| Power down | no pop |
| Quiet room | about -74 dBFS |

With the 100 ms delay, the first sound after a power up starts 100 ms
later. The levels that `tsx-audio` sets at boot cannot pop: the line
outputs and the amplifier are off at that time.

A capture that runs before a playback starts stops the playback: the
playback does not move until the capture ends. A playback that starts
first, and a capture after it, both work.

### Microphone

The panel has one digital (PDM) microphone on the codec. The kernel has the
digital microphone input of `tlv320aic32x4` (`ti,dmic-data-pin`).

| Part | Value |
|---|---|
| Data | SCLK/MFP3 of the codec. Register 81 is 0xdc during a capture, as in the vendor kernel. |
| Clock | MISO/MFP4, the ADC modulator clock: 2.048 MHz at 16 kHz, 1.024 MHz at 8 kHz |
| Supply | MICBIAS from LDOIN (register 0x68 during a capture) |
| Channels | Left and right give the same samples. Use one channel. |
| Rate | 16 kHz (tested) or 8 kHz (the vendor rate). At 48 kHz the microphone clock is 6.1 MHz, too fast for most PDM microphones. |

The ADC fine gain of the codec starts muted. Unmute it before a capture:

```sh
amixer -c 0 cset name='ADCFGA Left Mute Switch' off
amixer -c 0 cset name='ADCFGA Right Mute Switch' off
arecord -D hw:0,0 -f S16_LE -c 2 -r 16000 -d 10 /tmp/mic.wav
```

The capture device is stereo only (I2S). Playback and capture must use the
same rate. A capture at 16 kHz gives these levels:

| Test | Result |
|---|---|
| Room sound, 10 s | -56 dBFS RMS. The 100 ms blocks are from -72 dBFS (the noise floor) to -49 dBFS. |
| DC offset | about -1830 (16-bit) |
| 1 kHz tone from the panel speaker, DAC -30 dB, line output 0 dB | 1000.0 Hz at -47 dBFS |

`speaker-test -t sine` at 16 kHz gives a tone about 0.7 % too high (its
phase step does not divide the period). Use a WAV file with an exact sine
for frequency tests. `tsx-hw` reports `MIC=no`, because no voice service
of the xx50 uses the microphone.

Do not unbind the codec driver. An unbind and a new bind of `tlv320aic32x4`
cause a kernel oops.

## CPU and power rails

The stock U-Boot starts the CPU at 1 GHz with 1.25 V on the CPU supply.
`BogoMIPS 66.66` in the kernel log comes from the timer, not from the CPU
clock. Read the speed in `scaling_cur_freq`.

The DA9053 rail BUCKCORE (`buck1`, named `vddgp`) supplies the CPU core.
The kernel sets it from 0.9 V to 1.25 V, the lowest and the highest vendor
value. The other rails have no voltage limits in the device tree and stay
on. The kernel does not change them.

| Rail | Voltage at boot | Use |
|---|---|---|
| buck1 (`vddgp`) | 1.25 V | CPU core. cpufreq sets it. |
| buck2 | 1.3 V | Not known. Not changed. |
| buck3 | 1.225 V | Not known. Not changed. |
| buck4 | 2.5 V | Not known. Not changed. |
| ldo1, ldo2, ldo5, ldo6, ldo10 | 1.3 V | Not known. Not changed. |
| ldo3 | 3.3 V | Not known. Not changed. |
| ldo4 | 2.775 V | Not known. Not changed. |
| ldo7 | 2.75 V | Not known. Not changed. |
| ldo8 | 1.8 V | Not known. Not changed. |
| ldo9 | 1.5 V | Not known. Not changed. |

The operating points are the vendor table for 1 GHz parts:

| Frequency | CPU supply |
|---|---|
| 1000 MHz | 1.25 V |
| 900 MHz | 1.25 V |
| 800 MHz | 1.1 V |
| 600 MHz | 1.1 V |
| 400 MHz | 0.95 V |
| 333 MHz | 0.95 V |
| 167 MHz | 0.9 V |

The panel has no CPU temperature sensor that Linux can read. Mainline has no
thermal driver for the i.MX53. The DA9053 hwmon device shows the ADC
voltages. Its junction temperature (`temp8`) is not valid on this board.

## GPU

The kernel builds `drm/msm` as a module, with the MDP4, MDP5 and DPU display
parts off. The display stays on `imx-drm`. The GPU runs at 200 MHz. The
firmware files are `qcom/yamato_pm4.fw` and `qcom/yamato_pfp.fw` from Alpine
`linux-firmware-qcom`. `/etc/modules-load.d/tsx-xx50.conf` loads `msm` at
boot.

Mesa (freedreno) pairs the display with the render node through
`imx-drm_dri.so`. The renderer is "FD200", OpenGL ES 2.0. `kmscube` runs at
60 frames per second. The panel app does not use the GPU: on the Z430, LVGL
draws faster on the CPU.

## Browser

The xx50 has no browser kiosk. The Home Assistant frontend needs more CPU
time than one Cortex-A8 core has: a dashboard keeps the CPU at 100 percent.
The panel app shows the cards instead.

## I2C devices

| Bus | Address | Device |
|---|---|---|
| I2C1 | 0x48 | DA9053 PMIC (driver `da9052`) |
| I2C1 | 0x60, 0x61 | TLC59116 LED drivers of the light bars (driver `leds-tlc591xx`) |
| I2C2 | 0x18 | TLV320AIC3204 audio codec (driver `tlv320aic32x4`) |
| I2C2 | 0x54, 0x55 | M24M01 EEPROM (driver `at24`) |
| I2C3 | 0x38 | FT5x06 touch controller (driver `edt-ft5x06`) |

Before the LED driver starts, the TLC59116 parts also answer at 0x68, their
all-call address. The driver turns it off.

## Hardware facts file

`/usr/local/sbin/tsx-hw` writes the hardware facts to `/run/tsx/hw.conf`
for the tools of tsx-linux-common:

| Key | Value | Reason |
|---|---|---|
| `MIC` | `no` | The microphone works, but no voice service of the xx50 uses it. |
| `BT`, `WIFI`, `CAMERA` | `no` | The panel does not have these parts. |
| `PRESENCE` | `no` | The panel has no presence sensor. |
| `LIGHT` | `no` | The panel has no ambient light sensor. |
| `LEDBAR` | `no` | The panel has no USB port, so it cannot have the USB LED bar. The built-in light bars are LED devices. |

## Messages that are not errors

| Message | Cause |
|---|---|
| `ramoops: uncorrectable error in header` | The ramoops area is empty on the first start after power-on. |
| `coda ... vpu_fw_imx53.bin failed` | The image has no VPU firmware. The image does not use the VPU. |
| `failed to find fsl,imx53-iim regmap` | The IIM node in `imx53.dtsi` is not a syscon. This message shows on all i.MX53 boards. |
| `panel-simple panel: Specify missing bus_format` | The panel node sets no bus format. The display works. |
| `imx-sdma ... external firmware not found, using ROM firmware` | The image has no SDMA firmware file. The SSI uses scripts in the SDMA ROM. |
| `simple-amplifier audio-amplifier: supply VCC not found, using dummy regulator` | The amplifier supply is always on. The device tree gives no supply for it. |

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| A reboot does not complete after a kernel oops | The kernel stops in the device shutdown and still feeds the watchdog. | Remove the PoE power, or push the back button (hardware reset). |
| A short tap on the dark screen does nothing | The touch controller is in its monitor mode. | Check that `tsx-touch` runs (`rc-service tsx-touch status`). |
| `temp8` of the DA9053 shows about -126 °C | The PMIC does not measure the junction temperature on this board. | Ignore the value. |

## TSW-1050

The TSW-1050 has the same SoC as the TSS-752 (NXP i.MX53) and the same
kind of board. The device tree is `imx53-crestron-tsw1050.dts` of the kernel
branch `tsx-xx50-lts`. It uses the same value tags as the TSS-752 device
tree. The panel boots through mainline U-Boot, see [uboot.md](uboot.md). The
status of each model is in [compatibility.md](compatibility.md). The
TSW-1052 is expected to be the same board. Nobody has tested it.

| Part | Linux | Status |
|---|---|---|
| SoC | NXP i.MX53, one Cortex-A8 core, 1 GiB RAM in two banks | Tested |
| Boot | Mainline U-Boot on the SD card (eSDHC1), warm and cold boot | Tested |
| Boot splash | Ramdisk `/init` and `tsx-splash` on `fb0`, 1280x800 | Tested |
| Ethernet | FEC in RMII mode, SMSC LAN8720A at MDIO address 0, PHY reset GPIO7_6, PHY supply GPIO1_2 | Tested, 100 Mbit |
| Display | 1280x800 LVDS panel on LDB channel 0 (SPWG, 24 bit), `imx-drm` | Tested |
| Backlight | PWM2, 20 kHz, normal polarity (not inverted as on the TSS-752), `pwm-backlight` (0 to 255), with three enable GPIOs (GPIO1_13, GPIO2_12, GPIO7_10). The LED driver dims for a moment after each lower level, see [tessera.md](tessera.md#backlight). | Tested |
| Touch | EETI eGalax at I2C3 0x04, `egalax_ts`, interrupt GPIO3_4 level low, reset GPIO3_3 | Tested |
| Touch keys | Five key zones right of the picture, `touch-overlay`, `KEY_F13` to `KEY_F17` | Tested |
| EEPROM | M24M01 at I2C2 0x54, `at24`, read only. U-Boot reads the MAC address from it. | Tested |
| Audio playback | TLV320AIC3204 at I2C2 0x18, SSI2, `simple-audio-card` named `tsw1050-aic3204` | Tested: the speaker sound is clean by ear. |
| Audio capture | One digital (PDM) microphone on the codec, `ti,dmic-data-pin` of `tlv320aic32x4` | Tested at 16 kHz |
| Panel app | Tessera, 1280x800, 5 x 5 grid ([tessera.md](tessera.md)) | The first frame and the touch input are tested. The pairing with Home Assistant is not checked. |
| PMIC | DA9053 at I2C1 0x48, `da9052`. U-Boot reads its rails. | Not checked in Linux |
| CPU frequency | `cpufreq-dt`, operating points up to 800 MHz | Not checked. The top rate is a guess. |
| Watchdog | WDOG1, `imx2-wdt` | Not checked |

The panel has no light sensor, no light bars and no LEDs behind the keys. The
panel has no UART that you can use.

### Boot

U-Boot sets up the board before the kernel starts: the DDR (the DCD of
`u-boot.imx`), the AIPS bridges, the M4IF registers, the clock gates, the
backlight, the Ethernet supply and the PHY reset. The device tree has no
code for these steps. The kernel keeps the clock gates that U-Boot turned
on (`clk_ignore_unused` in the command line). The boot ROM leaves the DDR
and the PLL2 at 333 MHz, and U-Boot keeps these rates.

### MAC address

The MAC fuses of the tested panel are blank. U-Boot reads the MAC from the
board EEPROM (I2C2 0x54: the value `0xdeadbabe` at offset 0 and the MAC at
offset 0x10) and writes it to the `local-mac-address` of the `ethernet0`
node of the device tree. `board.sh` reads it from there. The card holds
no MAC.

### Ethernet

The FEC needs the 50 MHz reference clock of the PHY. The PHY supply
(GPIO1_2, the regulator `fec-pwr-on`) must be on before the PHY reset. The
device tree keeps the energy-detect power-down of the PHY off, because the PHY
stops its clock while the cable has no signal. What GPIO1_2 powers is not
known. A guess is the 50 MHz reference clock.

### Touch and keys

The eGalax sends 10-byte packets. It holds its interrupt line low while a
packet waits, so the interrupt is level low. The raw range is 0 to 32767 on
both axes. The picture covers x 0 to about 29900 and the full height. The
five keys are at x about 31700 to 32700. Their centers are at about 14, 32,
51, 68 and 88 percent of the height. The device tree maps the picture and
the keys with a `touch-overlay` node. A touch between the picture and the
keys is dropped. The driver resets the controller at each start. The reset
line is GPIO3_3.

The udev rule `60-tsx-xx50-touch.rules` links the touch controller of the
board to `/dev/input/tsx-touch`. The panel app reads that link.

### UART1

UART1 uses no DMA on this panel. With DMA, the SDMA reports "Timeout
waiting for CH0 ready" when a getty runs on `ttymxc0`.

### Parts that are not checked

- The PMIC, the CPU frequency table and the watchdog (table above).
- A `mic_sel_3v3` GPIO of the vendor board path may select a microphone.
  Its use is not known.
