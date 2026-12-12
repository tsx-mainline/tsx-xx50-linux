#!/usr/bin/env python3
"""Write the C++ project of a Tessera configuration, with a platformio.ini.

    generate.py <configuration.yaml>

This does what `esphome compile --only-generate <configuration.yaml>` does.
ESPHome 2026.11 builds a host program with its own ninja generator and no
longer writes platformio.ini. tessera/compile.sh builds with PlatformIO
("native"), and the source archive of tsx-aports holds that project. So this
script asks ESPHome for the PlatformIO writer and gives it the three options
that the host component of ESPHome 2026.9 set (platform, lib_ldf_mode and
lib_compat_mode).
Run it with the python of the ESPHome venv, with -I, and TZ=UTC.
"""
import sys


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    from esphome import __main__ as esphome_main
    from esphome.build_gen import platformio
    from esphome.core import CORE

    # write_cpp_file() writes platformio.ini for a toolchain that is not native.
    if hasattr(type(CORE), 'using_native_toolchain'):
        type(CORE).using_native_toolchain = property(lambda self: False)
    write_project = platformio.write_project

    def write_with_options():
        CORE.add_platformio_option('platform', 'platformio/native')
        CORE.add_platformio_option('lib_ldf_mode', 'off')
        CORE.add_platformio_option('lib_compat_mode', 'strict')
        write_project()

    platformio.write_project = write_with_options
    sys.argv = ['esphome', 'compile', '--only-generate', sys.argv[1]]
    sys.exit(esphome_main.main())


if __name__ == '__main__':
    main()
