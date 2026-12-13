#!/usr/bin/env python3
"""Listens to an Allen & Heath CQ over its own protocol (TCP 51326).

  python3 -I cq_watch.py [address] [--not ADDRESS] [--minutes N] [--port N]

Never changes the mixer: the only things it sends are read requests and
keepalives. Without an address it looks on this Mac's networks, again and again,
until a mixer other than --not turns up. Then it saves every current value and
prints each change made on the mixer or in an app: the message, and which bytes
of the snapshot moved. Meter values that go well above where they started are
printed too (kind[which value]=dB), and one packet of each kind a second goes in
the raw file. The files in ~/Library/Logs hold channel names, so never
commit or share them.

Message kinds come from github.com/jskeet/DemoCode, DigiMixer.CqSeries (Apache
2.0), tested by its author on a CQ-20B. Nothing here is copied from it.
"""
import asyncio, ipaddress, os, re, socket, struct, subprocess, sys, time

def opt(name, default=None): return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default
args = [a for i, a in enumerate(sys.argv[1:], 1) if not a.startswith("--") and not sys.argv[i - 1].startswith("--")]
EVERY = float(opt("--every", 4))         # seconds between snapshots; constant asking might hide change messages
PORT, MINUTES = int(opt("--port", 51326)), float(opt("--minutes", 240))
FOLDER = os.environ.get("MS_PROBE_FOLDER", os.path.expanduser("~/Library/Logs"))
STAMP, BEGAN = int(time.time()), time.monotonic()
log = open(f"{FOLDER}/MixingSurface-watch-cq-{STAMP}.txt", "w", buffering=1)
def say(s):
    line = f"{time.monotonic() - BEGAN:7.1f}  {s}"
    print(line, flush=True); log.write(line + "\n")

raw_file = open(f"{FOLDER}/MixingSurface-watch-cq-{STAMP}-raw.txt", "w", buffering=1)
def raw(d):
    """Everything that arrives except the middle of snapshots, in case the cutting-up is wrong."""
    raw_file.write(f"{time.monotonic() - BEGAN:.2f} {len(d)} {hexes(d[:64])}\n")

async def is_open(ip, limit):
    async with limit:
        try:
            _, w = await asyncio.wait_for(asyncio.open_connection(str(ip), PORT), 0.8)
            w.close(); return True
        except (OSError, asyncio.TimeoutError): return False

async def find(skip):
    while True:
        hosts = set()
        for ip, mask in re.findall(r"inet (\d+\.\d+\.\d+\.\d+) netmask 0x([0-9a-f]{8})", subprocess.run(["/sbin/ifconfig"], capture_output=True, text=True).stdout):
            n = ipaddress.ip_network(f"{ip}/{bin(int(mask, 16)).count('1')}", strict=False)
            if not n.is_loopback and 4 <= n.num_addresses <= 2048: hosts |= set(n.hosts())
        hosts, limit = sorted(h for h in hosts if str(h) != skip), asyncio.Semaphore(120)
        for h, ok in zip(hosts, await asyncio.gather(*(is_open(h, limit) for h in hosts))):
            if ok: return str(h)
        await asyncio.sleep(20)

def frame(kind, body=b""): return struct.pack("<BBI", 0x7F, kind, len(body)) + body
def hexes(b): return " ".join(f"{x:02X}" for x in b)

def spot(i):
    """In the terms of the notes: 280-byte channel blocks from 180 hex, 168-byte send blocks from 4D9C hex."""
    if 0x180 <= i < 0x4D9C: return f"block {(i - 0x180) // 0x118} +{(i - 0x180) % 0x118}"
    if 0x4D9C <= i < 0x7400: return f"sends {(i - 0x4D9C) // 0xA8} +{(i - 0x4D9C) % 0xA8}"
    return f"byte {i}"

class Refused(Exception): """The CQ takes one desktop app at a time, or two CQ MixPads."""

async def watch(host, kinds):
    r, w = await asyncio.wait_for(asyncio.open_connection(host, PORT), 5)
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); u.bind(("", 0)); u.setblocking(False)
    try: await listen(host, kinds, r, w, u)
    finally: w.close(); u.close()     # never hold on to the CQ's one place

async def listen(host, kinds, r, w, u):
    udp, meters = None, {}
    quiet, loud, saved, since, told = {}, {}, {}, time.monotonic(), 0      # for finding which meter is what
    def levels(d):
        """Values are 16 bits, 256 per dB around 8000 hex."""
        now, kind = time.monotonic(), d[1]
        if now - saved.get(kind, 0) >= 1: saved[kind] = now; raw_file.write(f"{now - BEGAN:.2f} UDP {d.hex()}\n")
        for i in range((len(d) - 6) // 2):
            db = (int.from_bytes(d[6 + 2 * i:8 + 2 * i], "little") - 0x8000) / 256
            if now - since < 3: quiet[kind, i] = max(quiet.get((kind, i), -128), db)
            elif db > quiet.get((kind, i), 128) + 10 and db > loud.get((kind, i), -80): loud[kind, i] = db
    base = previous = None
    bursts, waiting = {}, True
    def send(kind, body=b""): w.write(frame(kind, body))
    send(0x00, struct.pack("<H", u.getsockname()[1])); send(0x01)
    send(0x0B, b"\xFF" * 8192)        # which changes to pass on: all. CQ MixPad sends this; without it none came.
    send(0x0C, b"\x02\x00"); send(0x03)
    buf, asked, beat, end = b"", time.monotonic(), 0, time.monotonic() + MINUTES * 60
    def message(m):
        key = m[1:6]; v = int.from_bytes(m[6:], "little")
        b = bursts.setdefault(key, [[], 0, 0]); b[1] += 1; b[2] = time.monotonic()
        if not b[0] or b[0][-1] != v: b[0].append(v)
    def big(kind, body):
        nonlocal udp, base, previous, waiting
        if kind == 0x07:                # longer messages of the F7 sort: some repeat twice a second
            if body[:3] not in kinds: kinds[body[:3]] = 1; say(f"message 07 {hexes(body[:3])}, {len(body)} bytes: {hexes(body[3:27])}")
            return
        if kind == 0x0D and body == b"\0\0": raise Refused
        if kind not in kinds: say(f"message {kind:02X}, {len(body)} bytes: {hexes(body[:24])}")
        elif kind not in (0x00, 0x02, 0x04, 0x05, 0x0D) and kinds[kind] != body: say(f"message {kind:02X} again, {len(body)} bytes: {hexes(body[:48])}")
        kinds[kind] = body
        if kind == 0x00 and len(body) >= 2: udp = (host, struct.unpack("<H", body[:2])[0])
        if kind != 0x04: return
        waiting = False
        if base is None:
            base = previous = body
            say(f"Connected to {host}")
            path = f"{FOLDER}/MixingSurface-watch-cq-{STAMP}.bin"
            with open(path, "wb") as f: f.write(body)
            say("Listening. Change one thing at a time on the CQ. Ctrl-C stops. This never changes the mixer.")
            return
        still, previous = previous == body, body
        if not still or len(base) != len(body): return
        d = [i for i in range(len(body)) if body[i] != base[i]]
        if d: say("    snapshot: " + ", ".join(f"{spot(i)} {base[i]:02X}->{body[i]:02X}" for i in d[:24]) + (f" and {len(d) - 24} more" if len(d) > 24 else "")); base = body
    while time.monotonic() < end:
        now = time.monotonic()
        if udp and now - beat > 1: u.sendto(frame(0x05), udp); beat = now
        if now - asked > (EVERY if not waiting else EVERY + 6): send(0x03); asked, waiting = now, True
        for key, (values, n, last) in list(bursts.items()):
            if now - last > 0.6: say(f"[{hexes(key)}]  {' '.join(map(str, values[-60:]))}" + (f"  ({n} messages)" if n > 1 else "")); del bursts[key]
        if loud and now - told > 5:
            say("    levels: " + " ".join(f"{k:02X}[{i}]={db:.0f}" for (k, i), db in sorted(loud.items())[:60]) + (f" and {len(loud) - 60} more" if len(loud) > 60 else ""))
            told = now; loud.clear()
        while True:
            try: d = u.recv(65536)
            except (BlockingIOError, OSError): break
            if d[:1] == b"\xF7" and len(d) >= 8: say(f"by UDP: {hexes(d[:32])}"); continue
            if len(d) > 6 and d[0] == 0x7F: levels(d)
            if len(d) >= 6 and d[0] == 0x7F and (d[1], len(d)) not in meters: meters[d[1], len(d)] = 1; say(f"meters {d[1]:02X}, {len(d) - 6} bytes")
        try: d = await asyncio.wait_for(r.read(65536), 0.1)
        except asyncio.TimeoutError: continue
        if not d: say("The mixer closed the connection."); return
        buf += d
        raw(d)
        while buf:
            if buf[0] == 0xF7:
                if len(buf) < 8: break
                n = 9 if (buf[1], buf[3]) in ((0x12, 0x23), (0x13, 0x16)) else 8
                if len(buf) < n: break
                message(buf[:n]); buf = buf[n:]
            elif buf[0] == 0x7F:
                if len(buf) < 6: break
                n = 6 + struct.unpack("<I", buf[2:6])[0]
                if len(buf) < n: break
                big(buf[1], buf[6:n]); buf = buf[n:]
            else: say(f"Unexpected byte {buf[0]:02X}: {hexes(buf[:32])}"); return
    say("Time's up.")

async def main():
    host = args[0] if args else None
    if not host:
        say("Looking for a CQ on the network. Plug it in any time.")
        host = await find(opt("--not"))
        say(f"Found a mixer at {host}")
    told, kinds = False, {}         # kinds lasts across tries, so waiting doesn't print the same lines again and again
    while True:
        try: return await watch(host, kinds)
        except (Refused, OSError, asyncio.TimeoutError) as e:
            if not kinds and not told and not isinstance(e, Refused): raise      # never reached it: wrong address?
            # Otherwise wait: a refusal sometimes arrives as a plain hang-up.
            if not told: told = True; say("Another app has the CQ. Waiting for it to close.")
            await asyncio.sleep(5)

try: asyncio.run(main())
except KeyboardInterrupt: print("Stopped.")
except (OSError, asyncio.TimeoutError) as e: say(f"Couldn't connect: {e or 'no answer'}")
