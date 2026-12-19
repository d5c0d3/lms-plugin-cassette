#!/usr/bin/env python3
"""Pass connections on: relay.py tcp PORT unix PATH, or relay.py unix PATH tcp PORT (localhost only)."""
import asyncio
import os
import sys

kind, where, to_kind, to = sys.argv[1:]


async def pump(r, w):
    try:
        while data := await r.read(65536):
            w.write(data)
            await w.drain()
    except OSError:
        pass
    w.close()


async def serve(r, w):
    try:
        r2, w2 = await (asyncio.open_unix_connection(to) if to_kind == "unix"
                        else asyncio.open_connection("127.0.0.1", int(to)))
    except OSError:
        w.close()
        return
    await asyncio.gather(pump(r, w2), pump(r2, w))


async def main():
    if kind == "unix":
        if os.path.exists(where):
            os.remove(where)
        server = await asyncio.start_unix_server(serve, where)
    else:
        server = await asyncio.start_server(serve, "127.0.0.1", int(where))
    await server.serve_forever()


asyncio.run(main())
