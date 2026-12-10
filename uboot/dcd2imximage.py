#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Write the DDR setup (DCD) of a stock xx50 card as a U-Boot imximage.cfg.

    uboot/dcd2imximage.py [--model NAME] [--compare CFG] <card-image>

<card-image> is an image of a stock xx50 card (the first MiB is enough). The
i.MX53 boot ROM reads an IVT at card offset 0x400. Its DCD holds the DDR
setup of the panel. Every stock card has one: the Crestron U-Boot of the
Android panels and the EBOOT of the Windows CE panels.

The script writes an imximage.cfg to stdout: one DATA line per DCD write,
in the order of the DCD, with the register name in a comment. U-Boot
mkimage makes the same DCD bytes from it. Use the result as a board file
(board/crestron/xx50/imximage-<model>.cfg) of the U-Boot fork (uboot/UBOOT_REV).

--compare CFG  do not write a file. Compare the DATA lines of CFG with the
               DCD of the card and print the differences. Exit code 1 if
               they differ.

The script reads the card only. It refuses a signed image (CSF), a plugin
image and DCD commands other than plain writes.
"""
import argparse
import re
import struct
import sys

IVT_OFF = 0x400

# i.MX53 register names (reference manual). The DDR pads are in IOMUXC.
NAMES = {
    0x53FA8004: "IOMUXC_GPR1",
    0x53FA8554: "IOMUXC_SW_PAD_CTL_PAD_DRAM_DQM3",
    0x53FA8558: "IOMUXC_SW_PAD_CTL_PAD_DRAM_SDQS3",
    0x53FA8560: "IOMUXC_SW_PAD_CTL_PAD_DRAM_DQM2",
    0x53FA8564: "IOMUXC_SW_PAD_CTL_PAD_DRAM_SDODT1",
    0x53FA8568: "IOMUXC_SW_PAD_CTL_PAD_DRAM_SDQS2",
    0x53FA8570: "IOMUXC_SW_PAD_CTL_PAD_DRAM_SDCLK_1",
    0x53FA8574: "IOMUXC_SW_PAD_CTL_PAD_DRAM_CAS",
    0x53FA8578: "IOMUXC_SW_PAD_CTL_PAD_DRAM_SDCLK_0",
    0x53FA857C: "IOMUXC_SW_PAD_CTL_PAD_DRAM_SDQS0",
    0x53FA8580: "IOMUXC_SW_PAD_CTL_PAD_DRAM_SDODT0",
    0x53FA8584: "IOMUXC_SW_PAD_CTL_PAD_DRAM_DQM0",
    0x53FA8588: "IOMUXC_SW_PAD_CTL_PAD_DRAM_RAS",
    0x53FA8590: "IOMUXC_SW_PAD_CTL_PAD_DRAM_SDQS1",
    0x53FA8594: "IOMUXC_SW_PAD_CTL_PAD_DRAM_DQM1",
    0x53FA86F0: "IOMUXC_SW_PAD_CTL_GRP_ADDDS",
    0x53FA86F4: "IOMUXC_SW_PAD_CTL_GRP_DDRMODE_CTL",
    0x53FA86FC: "IOMUXC_SW_PAD_CTL_GRP_DDRPKE",
    0x53FA8714: "IOMUXC_SW_PAD_CTL_GRP_DDRMODE",
    0x53FA8718: "IOMUXC_SW_PAD_CTL_GRP_B0DS",
    0x53FA871C: "IOMUXC_SW_PAD_CTL_GRP_B1DS",
    0x53FA8720: "IOMUXC_SW_PAD_CTL_GRP_CTLDS",
    0x53FA8724: "IOMUXC_SW_PAD_CTL_GRP_DDR_TYPE",
    0x53FA8728: "IOMUXC_SW_PAD_CTL_GRP_B2DS",
    0x53FA872C: "IOMUXC_SW_PAD_CTL_GRP_B3DS",
    0x63FD9000: "ESDCTL_ESDCTL",
    0x63FD9004: "ESDCTL_ESDPDC",
    0x63FD9008: "ESDCTL_ESDOTC",
    0x63FD900C: "ESDCTL_ESDCFG0",
    0x63FD9010: "ESDCTL_ESDCFG1",
    0x63FD9014: "ESDCTL_ESDCFG2",
    0x63FD9018: "ESDCTL_ESDMISC",
    0x63FD901C: "ESDCTL_ESDSCR",
    0x63FD9020: "ESDCTL_ESDREF",
    0x63FD902C: "ESDCTL_ESDRWD",
    0x63FD9030: "ESDCTL_ESDOR",
    0x63FD9038: "ESDCTL_ESDCFG3_LP",
    0x63FD9040: "ESDCTL_ZQHWCTRL",
    0x63FD9058: "ESDCTL_ODTCTRL",
    0x63FD907C: "ESDCTL_DGCTRL0",
    0x63FD9080: "ESDCTL_DGCTRL1",
    0x63FD9088: "ESDCTL_RDDLCTL",
    0x63FD9090: "ESDCTL_WRDLCTL",
    0x63FD909C: "ESDCTL_ZQLP2CTL",
    0x63FD90F8: "ESDCTL_MUR",
}


def esdscr_note(v):
    """A short text for a write to ESDSCR (a command to the memory)."""
    if v == 0:
        return "end of the configuration request"
    cmd = (v >> 4) & 7
    cs = (v >> 3) & 1
    if cmd == 3:
        return f"MRW MR{(v >> 16) & 0xFF} = 0x{v >> 24:02x}, CS{cs}"
    if cmd == 0:
        return f"normal operation, CS{cs}"
    return f"command {cmd}, CS{cs}"


def die(msg):
    print(f"dcd2imximage: ERROR: {msg}", file=sys.stderr)
    sys.exit(1)


def read_dcd(path):
    with open(path, "rb") as f:
        b = f.read(0x1000)
    if len(b) < 0x1000:
        die(f"{path} is too short")
    hdr, _entry, _r1, dcd, bdata, self_, csf, _r2 = struct.unpack("<8I", b[IVT_OFF:IVT_OFF + 32])
    if hdr & 0xFF != 0xD1:
        die(f"no IVT at 0x400 of {path} (header 0x{hdr:08x})")
    if csf:
        die(f"the IVT of {path} points to a CSF: a signed image is not supported")
    bd = IVT_OFF + bdata - self_
    off = IVT_OFF + dcd - self_
    # Old images put the DCD right after start and length (8 bytes). Then
    # there is no plugin word.
    if off >= bd + 12 and struct.unpack("<I", b[bd + 8:bd + 12])[0]:
        die(f"{path} is a plugin image: not supported")
    if b[off] != 0xD2:
        die(f"no DCD at 0x{off:x} of {path}")
    ln = struct.unpack(">H", b[off + 1:off + 3])[0]
    writes, p = [], off + 4
    while p < off + ln:
        tag, clen, par = b[p], struct.unpack(">H", b[p + 1:p + 3])[0], b[p + 3]
        if tag != 0xCC or par != 0x04:
            die(f"DCD command 0x{tag:02x}/0x{par:02x} at 0x{p:x}: only 32-bit writes are supported")
        body = b[p + 4:p + clen]
        writes += [struct.unpack(">II", body[i:i + 8]) for i in range(0, len(body), 8)]
        p += clen
    return off, ln, writes


def cfg_text(path, model, off, ln, writes):
    out = [
        "/* SPDX-License-Identifier: GPL-2.0+ */",
        "/*",
        f" * DDR setup of the Crestron {model or 'xx50 panel'} (LPDDR2, two chip selects",
        " * of 512 MiB: CSD0 at 0x70000000, CSD1 at 0xb0000000).",
        " *",
        f" * Made by dcd2imximage.py from the DCD of a stock card ({ln} bytes at card",
        f" * offset 0x{off:x}): the same writes in the same order. mkimage makes the",
        " * same DCD bytes from this file. See doc/imx/mkimage/imximage.txt.",
        " */",
        "",
        "IMAGE_VERSION 2",
        "BOOT_FROM sd",
        "",
    ]
    for a, v in writes:
        name = NAMES.get(a, "unknown register")
        if a == 0x63FD901C:
            name += ": " + esdscr_note(v)
        out.append(f"DATA 4 0x{a:08x} 0x{v:08x}\t/* {name} */")
    return "\n".join(out) + "\n"


def cfg_writes(path):
    res = []
    with open(path) as f:
        for line in f:
            m = re.match(r"\s*DATA\s+4\s+(0x[0-9a-fA-F]+)\s+(0x[0-9a-fA-F]+)", line)
            if m:
                res.append((int(m.group(1), 16), int(m.group(2), 16)))
    return res


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--model")
    ap.add_argument("--compare")
    ap.add_argument("card")
    a = ap.parse_args()
    off, ln, writes = read_dcd(a.card)
    if a.compare:
        have = cfg_writes(a.compare)
        if have == writes:
            print(f"dcd2imximage: {a.compare} has the {len(writes)} writes of the DCD of {a.card}, in the same order")
            return 0
        print(f"dcd2imximage: {a.compare} differs from the DCD of {a.card}")
        for i in range(max(len(have), len(writes))):
            h = have[i] if i < len(have) else None
            w = writes[i] if i < len(writes) else None
            if h != w:
                fh = f"0x{h[0]:08x}=0x{h[1]:08x}" if h else "-"
                fw = f"0x{w[0]:08x}=0x{w[1]:08x}" if w else "-"
                print(f"  write {i}: cfg {fh}, card {fw}")
        return 1
    sys.stdout.write(cfg_text(a.card, a.model, off, ln, writes))
    return 0


if __name__ == "__main__":
    sys.exit(main())
