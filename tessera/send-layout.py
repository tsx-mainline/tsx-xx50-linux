#!/usr/bin/env python3
"""Send a demo layout with display tiles only to a Tessera screen.

    send-layout.py --tessera <tree> --host <address> [--port 6053]
                   --key-file <file> [--name <device name>] [--dry-run]

<tree>     the Tessera tree of tessera/build.sh (<work-dir>/config/tessera).
           The script uses its message code (screen_manager/app), as
           diagnostics/send_layout.py of Tessera does.
<file>     the API encryption key of the panel: 32 bytes in base64, as in
           /run/tsx/esphome.key on the panel (copy it for the test).
<name>     the device name of the panel (default: not checked).

This is a test tool. It sends the demo layout as the Tessera add-on does, and
the add-on replaces it at its next sync. Do not use it on a panel that the
add-on manages.

The layout has a clock, a weather card, a sensor value and a sensor history
graph. The states are demo values in the message, not Home Assistant
entities. No tile switches a device. --dry-run makes the messages and
does not connect. Needs aioesphomeapi.
"""
import argparse
import asyncio
import json
import math
import re
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

# Display tiles only. A tile type that switches or sets a device (light,
# switch, cover, climate, fan, media_player, scene, script, button, lock,
# number, select, vacuum) is not allowed here.
TILES = [
    {'entity': 'screen.clock', 'name': '', 'options': {'display': 'digital'}},
    {'entity': 'weather.tsx_demo', 'name': 'Outside', 'options': {'display': 'forecast'}},
    {'entity': 'sensor.tsx_demo_temperature', 'name': 'Room', 'options': {'icon': 'thermometer'}},
    {'entity': 'sensor.tsx_demo_humidity', 'name': 'Humidity', 'options': {'display': 'graph', 'size': 'wide',
                                                                          'icon': 'water-percent'}},
]
DISPLAY_DOMAINS = ('screen.', 'weather.', 'sensor.')


def states():
    return {
        'weather.tsx_demo': {'state': 'partlycloudy', 'attributes': {'temperature': 14.5, 'temperature_unit': '°C'}},
        'sensor.tsx_demo_temperature': {'state': '21.5', 'attributes': {'unit_of_measurement': '°C'}},
        'sensor.tsx_demo_humidity': {'state': '48', 'attributes': {'unit_of_measurement': '%'}},
    }


def forecast(now):
    days = ['sunny', 'partlycloudy', 'rainy', 'cloudy', 'partlycloudy', 'sunny', 'cloudy']
    return [{'datetime': (now + timedelta(days=i)).isoformat(), 'condition': c, 'temperature': 17 - i % 3,
             'templow': 8 + i % 2, 'precipitation': 3.0 if c == 'rainy' else 0,
             'precipitation_probability': 80 if c == 'rainy' else 10} for i, c in enumerate(days)]


def hourly(now):
    start = now.replace(minute=0, second=0, microsecond=0)
    return [{'datetime': (start + timedelta(hours=i)).isoformat(), 'condition': 'partlycloudy',
             'temperature': round(12 + 3 * math.sin(i / 24 * 2 * math.pi), 1), 'precipitation': 0,
             'precipitation_probability': 10} for i in range(48)]


def configuration(app, grid):
    core, layout_migrations, page_layout = app
    for tile in TILES:
        if not tile['entity'].startswith(DISPLAY_DOMAINS):
            raise SystemExit(f'{tile["entity"]}: only display tiles')
    now = datetime.now(timezone.utc)
    layout = core.validate_layout({'title': 'TSS-752 demo', 'tiles': [dict(t) for t in TILES]})
    for tile, slot in zip(layout['tiles'], grid.pack(layout['tiles'])):
        tile['slot'] = slot
    record = layout_migrations.migrate_legacy(layout, grid)
    tiles = page_layout.compile_tiles(record['layout'], grid)
    found = states()
    values = []
    for i, tile in enumerate(tiles):
        weather = tile['entity'].startswith('weather.')
        extra = core.extras(tile, found, forecast(now) if weather else None, None, hourly(now) if weather else None,
                            now, week=True)
        message = core.state_message(i, tile, found, extra, week=True)
        if tile['entity'] == 'sensor.tsx_demo_humidity':
            message['history'] = {'hours': 24, 'values': [round(45 + 8 * math.sin(k / 4), 1) for k in range(24)]}
        values.append(message)
    bars = [[{'k': 'clock'}] for _ in record['layout']['pages']]
    region = {'keepalive': 120, 'clock_24h': True, 'numbers': 'point', 'group_min': 1, 'percent_space': False}
    return record, values, bars, region


def load_app(tree):
    app_dir = (tree / 'screen_manager' / 'app').resolve()
    # Appended: the standard library and the installed packages come first.
    sys.path.append(str(app_dir))
    import core
    import layout_migrations
    import page_delivery
    import page_layout
    for module in (core, layout_migrations, page_delivery, page_layout):
        if Path(module.__file__).resolve().parent != app_dir:
            raise SystemExit(f'{module.__name__} comes from {module.__file__}, not from {app_dir}')
    return (core, layout_migrations, page_layout), page_delivery


async def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('--tessera', type=Path, required=True)
    p.add_argument('--host', default='')
    p.add_argument('--port', type=int, default=6053)
    p.add_argument('--key-file', type=Path)
    p.add_argument('--name', default=None)
    p.add_argument('--dry-run', action='store_true')
    args = p.parse_args()
    app, page_delivery = load_app(args.tessera)
    core = app[0]
    if args.dry_run:
        record, values, bars, _ = configuration(app, core.Grid(3, 3))
        print(json.dumps({'pages': len(record['layout']['pages']), 'tiles': [v.get('e', v) for v in values]},
                         ensure_ascii=False, default=str)[:2000])
        return
    if not args.host or not args.key_file:
        raise SystemExit('--host and --key-file are necessary without --dry-run')
    from aioesphomeapi import APIClient
    key = args.key_file.read_text().strip()
    if not re.fullmatch(r'[A-Za-z0-9+/]{43}=', key):
        raise SystemExit(f'{args.key_file} does not hold an API key (44 characters of base64)')
    client = APIClient(args.host, args.port, None, noise_psk=key, client_info='TSX demo layout',
                       expected_name=args.name)
    await client.connect(login=True)
    try:
        entities, services = await client.list_entities_services()
        inbox = next(e for e in entities if type(e).__name__ == 'TextInfo' and e.name == 'Tile settings')
        shape_entity = next(e for e in entities if e.name == 'Screen layout')
        found = asyncio.get_running_loop().create_future()

        def on_state(update):
            if getattr(update, 'key', None) != shape_entity.key or found.done():
                return
            shape = core.parse_shape(getattr(update, 'state', None))
            if shape:
                found.set_result(core.Grid(shape['columns'], shape['rows']))
        client.subscribe_states(on_state)
        grid = await asyncio.wait_for(found, 10)
        service = next(s for s in services if s.name == 'screen_message')

        async def send(message):
            answer = await client.execute_service(
                service, {'message': json.dumps(message, ensure_ascii=False, separators=(',', ':'))},
                return_response=True)
            if answer is None or not answer.success:
                raise RuntimeError(answer.error_message if answer else 'no answer from the screen')
            return json.loads(answer.response_data)
        started = time.monotonic()
        record, values, bars, region = configuration(app, grid)
        await page_delivery.Sender(send).synchronize(inbox.object_id, record, region, values, bars)
        print(f'layout sent in {time.monotonic() - started:.1f} s: grid {grid.columns}x{grid.rows}, '
              f'{len(record["layout"]["pages"])} pages, {len(values)} tiles')
    finally:
        await client.disconnect()


if __name__ == '__main__':
    asyncio.run(main())
