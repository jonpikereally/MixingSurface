#!/usr/bin/env python3
"""A pretend SQ for the mixer's own protocol (TCP 51326), reading side only.

Written from the notes in hrueger/allen-heath-sq-tools, not from the app's code.
It's strict: anything except the known read requests, solo and the
EQ, gate and compressor switches is logged as
WRITE, and test.sh fails if that ever happens. Solos are logged as SOLO and
passed on to the other apps but not back to the sender, as a real SQ-5 does.

  python3 -I fake_sq_native.py [port] [--size N] [--wrong] [--hang-up] [--log FILE]

Levels and mutes agree with fake_mixer.py in linear taper. --wrong changes one.
"""
import os, socket, struct, sys, threading, time

def opt(name, default=None): return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default
port = int(sys.argv[1]) if len(sys.argv) > 1 and sys.argv[1].isdigit() else 51326
size = int(opt("--size", 97376))
log = open(opt("--log", os.devnull), "w", buffering=1)

def msg(kind, body=b""): return struct.pack("<BBI", 0x7F, kind, len(body)) + body
def level(db): return struct.pack("<H", 0 if db is None else int(0x8000 + db * 256))

SWITCHES = {b"\x38\x11\x1a": ("EQ", 173), b"\x08\x0f\x0c": ("GATE", 121), b"\x08\x13\x0c": ("COMP", 302)}
switched = {(0x2C, 302): 1}          # input 45's compressor starts on
apps, lock = {}, threading.Lock()         # connected and past the greeting; one writer at a time
def tell(c, data):
    with lock: c.sendall(data)
def relay(sender, data):
    for c in [a for a in list(apps) if a is not sender]:
        try: tell(c, data)
        except OSError: pass

def everything():
    b = bytearray(97376)
    def channel(place, name, db, mute=False):
        at = 884 + place * 336
        b[at:at + len(name)] = name
        b[at + 332] = 2 if mute else 0
        b[43520 + place * 300 + 96:43520 + place * 300 + 98] = level(db)
    for i in range(48): channel(i, {0: b"Vox", 1: b"Gtr L", 4: b"Keys\xff", 6: b"Sax  "}.get(i, b""), -20 if i % 2 else 0)
    for i in range(4): channel(0x40 + i, b"Verb" if i == 0 else b"", -20 if i % 2 else 0)
    for i in range(12): channel(0x58 + i, b"WedgeA" if i == 0 else b"", 0)
    channel(0x68, b"Main", 0)
    b[884 + 16:884 + 21] = b"\xff\x00\xff\x00\x01"          # input 1 is purple
    for (place, at), on in switched.items(): b[884 + place * 336 + at] = on
    if "--stuck" in sys.argv: b[884 + 0x2C * 336 + 173] = 0
    if "--wrong" in sys.argv: b[884 + 2 * 336 + 332] = 2
    return bytes(b[:size]) + bytes(max(0, size - len(b)))

def serve(c):
    buf, meters = b"", [None]
    def need(kinds):
        nonlocal buf
        while True:
            while len(buf) >= 6:
                if buf[0] == 0xF7 and len(buf) < 8: break
                if buf[:4] == bytes.fromhex("f708150c") and buf[5] == 0 and buf[6] < 2 and buf[7] == 0:
                    log.write(f"SOLO {buf[4]:02X} {buf[6]}\n"); relay(c, buf[:8]); buf = buf[8:]; continue
                if buf[0] == 0xF7 and buf[1:4] in SWITCHES and buf[5] == 0 and buf[6] < 2 and buf[7] == 0:
                    name, at = SWITCHES[buf[1:4]]
                    switched[buf[4], at] = buf[6]; log.write(f"{name} {buf[4]:02X} {buf[6]}\n"); relay(c, buf[:8]); buf = buf[8:]; continue
                if buf[0] != 0x7F: log.write("WRITE " + buf[:8].hex() + "\n"); buf = buf[8:] if buf[0] == 0xF7 else b""; continue
                kind, n = buf[1], struct.unpack("<I", buf[2:6])[0]
                if len(buf) < 6 + n: break
                body, buf = buf[6:6 + n], buf[6 + n:]
                expected = {0x00: 2, 0x01: 0, 0x14: 0, 0x0B: 2, 0x0A: 8192, 0x0D: 0, 0x11: 0, 0x0F: 0, 0x03: 0}
                if expected.get(kind) != n: log.write(f"WRITE {kind:02X} {n}\n"); continue
                log.write(f"ASK {kind:02X}\n")
                if kind in kinds: return body
            d = c.recv(65536)
            if not d: raise ConnectionError
            buf += d
    client = struct.unpack("<H", need([0x00]))[0]
    if "--hang-up" in sys.argv: return
    c.sendall(msg(0x00, struct.pack("<H", 50001))); need([0x01])
    c.sendall(msg(0x02, bytes([4, 1, 6, 13, 0x10, 0x27]) + bytes(6))); need([0x14])
    c.sendall(msg(0x15, bytes(720))); need([0x0B])
    c.sendall(msg(0x0C, b"\x01\x00"))
    assert need([0x0A]) == b"\xff" * 8192
    stop = threading.Event()
    def send_meters():
        u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        # Kind 16: threes of 16-bit levels. Input 1 at -10 (both sides -9), LR at -20, the rest silent.
        v = [0x1201] * 584
        v[0], v[1], v[72 * 3], v[72 * 3 + 1] = (0x8000 - n * 256 for n in (10, 9, 20, 20))
        meters = msg(0x16, struct.pack("<584H", *v))
        while not stop.wait(0.05):
            try: u.sendto(msg(0x06, bytes(1056)), ("127.0.0.1", client)); u.sendto(meters, ("127.0.0.1", client))
            except OSError: return
    threading.Thread(target=send_meters, daemon=True).start()
    try:
        # A live change arrives first, then big blocks in awkward pieces.
        data = bytes.fromhex("f707070c00000100") + msg(0x0E, bytes(8200)) + msg(0x04, bytes(300)) + msg(0x04, everything()) + msg(0x08, bytes(5407)) + msg(0x19)
        for i in range(0, len(data), 1337): c.sendall(data[i:i + 1337])
        apps[c] = True
        while True:
            need([0x03])
            tell(c, msg(0x04, everything()))           # as a real SQ-5 does
    finally: stop.set(); apps.pop(c, None)

s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", port)); s.listen(4)
def client(c):
    log.write("CONNECTED\n")
    try: serve(c)
    except (ConnectionError, OSError): pass
    log.write("CLOSED\n"); c.close()
while True: threading.Thread(target=client, args=(s.accept()[0],), daemon=True).start()
