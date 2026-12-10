# Compatibility

This page lists the xx50 models and their support status. Update this page
when a model gets a test on hardware or when the code for a model changes.

## Status values

| Status | Meaning |
|---|---|
| Tested | The system runs on this model on hardware. |
| Expected | The model has the same board as a tested model. Nobody has run the system on it. |
| Gap | The hardware differs from a tested model, and the code does not handle the difference. The system can start, but some parts can be wrong. |
| Not supported | The code has nothing for this model. |

## Models

The vendor kernel selects a board path from the product ID of the panel
(six straps on GPIO6_7 to GPIO6_12). Mainline U-Boot reads the same
straps. The board path sets the pins and the parts. The device tree of this
project holds the values of one board path. A TSS model and a TSW model with
the same board path are the same hardware.

| Model | Product ID | Vendor board path | Status | Notes |
|---|---|---|---|---|
| TSS-752 | 0x26 | `TSM750` | Tested | The device tree `imx53-crestron-tss752.dts`. Stock U-Boot or mainline U-Boot on the card. |
| TSW-1050 | 0x2F | `TSW1050` | Tested | The device tree `imx53-crestron-tsw1050.dts`. Mainline U-Boot only: the stock card holds Crestron EBOOT, which the boot ROM starts. The parts are in the table below. |
| TSW-1052 | not known | `TSW1050` | Expected | The same board as the TSW-1050 (the vendor path). Nobody has run the system on a TSW-1052. |
| TSW-752 | 0x3E | `TSW750` | Gap | The same SoC and display mode as the TSS-752. Other pins and parts are possible. Nobody has run the system on a TSW-752. |
| TSW-552 | not known | `TSW550` (probably) | Not supported | |

## TSW-1050 parts

| Part | Status |
|---|---|
| Boot (warm and cold), boot splash at 1280x800 | Tested |
| Display, 1280x800 LVDS | Tested |
| Ethernet, MAC address from the board EEPROM | Tested |
| Touch and the five touch keys (`KEY_F13` to `KEY_F17`) | Tested |
| Speaker | Tested by ear |
| One PDM microphone at 16 kHz | Tested |
| Tessera: first frame and touch input | Tested |
| Pairing with Home Assistant | Not checked |
| Light sensor | The panel has none |
| LEDs behind the keys | The panel has none |

The parts of the TSS-752 are in [hardware.md](hardware.md).

## Panel app and profiles

The panel app is Tessera ([tessera.md](tessera.md)). The build makes one
program for each board.

| Profile ([userland.md](userland.md), "Profiles") | TSS-752 | TSW-1050 |
|---|---|---|
| `tessera` (default) | Tested with the previous panel app. The profile image is not tested on hardware. | Tested: first frame and touch input. Home Assistant pairing is not checked. The program has the board file `tessera/boards/tsw1050.yaml`. |
| `console` | Not tested on hardware | Not tested on hardware |

## Card

| Item | Status | Notes |
|---|---|---|
| SDHC card, 4 GB to 32 GB | Tested | The image needs 2.1 GiB. |
| Stock U-Boot 2009.08 (TSS-752) | Tested | The image keeps the stock U-Boot and env of the card dump. |
| Mainline U-Boot | Tested on a TSS-752 and a TSW-1050 | One binary for all models. It finds the model from the product straps. The same card layout, env and retry counters as the stock U-Boot ([uboot.md](uboot.md)). |
