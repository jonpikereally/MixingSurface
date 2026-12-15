#!/usr/bin/env python3
"""A pretend SQ for the mixer's own protocol (TCP 51326), reading side only.

Written from the notes in hrueger/allen-heath-sq-tools, not from the app's code.
It's strict: anything except the known read requests, solo, selecting a channel and a
channel's settings within their range is logged as
WRITE (so is anything sent to an aux's compressor), and test.sh fails if that ever happens. Solos are logged as SOLO and
passed on to the other apps but not back to the sender, as a real SQ-5 does.

  python3 -I fake_sq_native.py [port] [--size N] [--wrong] [--hang-up] [--layer-key] [--log FILE]

Levels and mutes agree with fake_mixer.py in linear taper. --wrong changes one.
Its layers are an SQ-5's as it starts, and it shows layer A. --layer-key shows layer B, and
says so as each app connects. A select picks whatever is on its strip of the layer shown,
whichever channel it names, as a real SQ does; it's logged as SELECT and the place picked.
An app's layer change is taken without an answer, as an SQ-Rack does, and logged as LAYER.
"""
import os, socket, struct, sys, threading, time

def opt(name, default=None): return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default
port = int(sys.argv[1]) if len(sys.argv) > 1 and sys.argv[1].isdigit() else 51326
size = int(opt("--size", 97376))
log = open(opt("--log", os.devnull), "w", buffering=1)

def msg(kind, body=b""): return struct.pack("<BBI", 0x7F, kind, len(body)) + body
def level(db): return struct.pack("<H", 0 if db is None else int(0x8000 + db * 256))

# code and index: name in the log, where it is, what it starts as, lowest and highest
CONTROLS = {
    "080e0c": ("HPF", 87, 0, 0, 1), "080f0c": ("GATE", 121, 0, 0, 1), "08130c": ("COMP", 302, 0, 0, 1), "38111a": ("EQ", 173, 1, 0, 1),
    "080e0d": ("HPF-FREQ", 84, 0x5396, 10699, 41315), "080f0e": ("GATE-THR", 98, 0x6200, 0x3800, 0x9200), "38130e": ("COMP-THR", 248, 0x7A00, 0x5200, 0x9200),
    "38110c": ("LF-GAIN", 124, 0x8000, 0x7100, 0x8F00), "38110d": ("LF-FREQ", 126, 0x4797, 10699, 56623),
    "381110": ("LM-GAIN", 130, 0x8000, 0x7100, 0x8F00), "381111": ("LM-FREQ", 132, 0x6811, 10699, 56623),
    "381113": ("HM-GAIN", 136, 0x8000, 0x7100, 0x8F00), "381114": ("HM-FREQ", 138, 0xA72E, 10699, 56623),
    "0e0e0e": ("HPF-SLOPE", 86, 1, 1, 3), "0f0f0f": ("GATE-DEPTH", 100, 37888, 32768, 48128), "0f0f10": ("GATE-ATT", 92, 12966, 10123, 32633),
    "0f0f12": ("GATE-HOLD", 96, 30840, 23832, 39912), "0f0f11": ("GATE-REL", 94, 31584, 23832, 35747),
    "13130f": ("RATIO", 267, 20, 0, 40), "131311": ("COMP-ATT", 244, 21823, 8801, 32633), "131312": ("COMP-REL", 246, 31374, 27996, 37541),
    "131310": ("MAKE-UP", 250, 32768, 32768, 37376), "111112": ("LM-WIDTH", 134, 16, 1, 25), "111115": ("HM-WIDTH", 140, 16, 1, 25),
    "381116": ("HF-GAIN", 142, 0x8000, 0x7100, 0x8F00), "381117": ("HF-FREQ", 144, 0xCB30, 10699, 56623),
}
CONTROLS = {code + "00": c for code, c in CONTROLS.items()}
CONTROLS |= {
    "11110e00": ("LF-WIDTH", 128, 16, 1, 25), "11110f00": ("LF-SHAPE", 129, 0, 0, 11), "11111800": ("HF-WIDTH", 146, 16, 1, 25), "11111900": ("HF-SHAPE", 147, 0, 0, 10),
    "12120c00": ("GEQ", 241, 1, 0, 1), **{f"12120e{i:02x}": (f"GEQ-{i}", 176 + 2 * i, 0x8000, 0x7400, 0x8C00) for i in range(28)},
}
SHAPES = {"LF-SHAPE": (0, 6, 11), "HF-SHAPE": (0, 7, 10)}
def has(place, code):
    """Inputs have no graphic EQ, mixes no high-pass or gate, and nobody touches an aux's compressor."""
    part = code[2:4]
    if place < 0x30: return part != "12"
    return place == 0x68 and part in ("11", "12", "13") or 0x58 <= place < 0x60 and part in ("11", "12")
changed = {(0x2C, "08130c00"): 1, (0x58, "08130c00"): 1, (0x58, "13130f00"): 40}     # input 45's compressor starts on, and aux 1 has a limiter
apps, lock = {}, threading.Lock()         # connected and past the greeting; one writer at a time
def tell(c, data):
    with lock: c.sendall(data)
def relay(sender, data):
    for c in [a for a in list(apps) if a is not sender]:
        try: tell(c, data)
        except OSError: pass

LAYERS = [[(1, i) for i in range(16)], [(1, i) for i in range(16, 32)],
          [(1, p) for p in [*range(0x20, 0x29), 0x2A, 0x2C, 0x2E, *range(0x40, 0x44)]],
          [(1, p) for p in [*range(0x58, 0x60), *range(0x48, 0x4C), *range(0x6B, 0x6F)]],
          [(1, 0x68), *((1, p) for p in range(0x73, 0x76)), *((2, n) for n in range(8))], [], [], []]
SHOWN = 1 if "--layer-key" in sys.argv else 0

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
    b[74] = 0x80                                              # 47 and 48 are a stereo pair
    b[61] = b[62] = 4; b[65] = 8                              # 8 auxes and 4 groups
    b[884 + 16:884 + 21] = b"\xff\x00\xff\x00\x01"          # input 1 is purple
    for place in range(0x78):
        for code, (_, at, value, _, top) in CONTROLS.items():
            if "--stuck" not in sys.argv: value = changed.get((place, code), value)
            i = 884 + place * 336 + at
            b[i:i + (1 if top < 256 else 2)] = bytes([value]) if top < 256 else struct.pack("<H", value)
    # Layers A to F: FF, then 32 strips of kind (1 a channel, 2 a DCA), number and 0.
    for l, strips in enumerate(LAYERS):
        b[104 + l * 97] = 0xFF
        for s, (kind, n) in enumerate(strips): b[104 + l * 97 + 1 + s * 3:104 + l * 97 + 4 + s * 3] = bytes([kind, n, 0])
    if "--wrong" in sys.argv: b[884 + 2 * 336 + 332] = 2
    return bytes(b[:size]) + bytes(max(0, size - len(b)))

def serve(c):
    buf, meters = b"", [None]
    def need(kinds):
        nonlocal buf
        global SHOWN
        while True:
            while len(buf) >= 6:
                if buf[0] == 0xF7 and len(buf) < 8: break
                if buf[:4] == bytes.fromhex("f708150c") and buf[5] == 0 and buf[6] < 2 and buf[7] == 0:
                    log.write(f"SOLO {buf[4]:02X} {buf[6]}\n"); relay(c, buf[:8]); buf = buf[8:]; continue
                if buf[:4] == bytes.fromhex("f708090e") and buf[4] < 6 and buf[5:8] == b"\x00\x00\x00":
                    SHOWN = buf[4]; log.write(f"LAYER {SHOWN:02X}\n"); buf = buf[8:]; continue
                # A Sel key, as a real SQ says it and answers it: by strip, on the layer it shows.
                if buf[:4] == bytes.fromhex("f708090c") and buf[4] < 32 and buf[5:7] == b"\x00\x01" and buf[7] < 0x78:
                    strips = LAYERS[SHOWN]; kind, place = strips[buf[4]] if buf[4] < len(strips) else (0, 0)
                    buf = buf[8:]
                    if kind != 1: log.write("SELECT NOTHING\n"); continue
                    log.write(f"SELECT {place:02X}\n"); told = bytes.fromhex("f734340c01") + bytes([0xFF if 0x6B <= place <= 0x6E else place]) + b"\x01\x00"
                    relay(c, told); tell(c, told); continue
                code = buf[1:4].hex() + f"{buf[5]:02x}"
                if buf[0] == 0xF7 and code in CONTROLS and has(buf[4], code):
                    value = buf[6] | buf[7] << 8
                    name, _, _, low, high = CONTROLS[code]
                    if low <= value <= high and value in SHAPES.get(name, (value,)):
                        changed[buf[4], code] = value; log.write(f"SET {name} {buf[4]:02X} {value}\n"); relay(c, buf[:8]); buf = buf[8:]; continue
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
        if "--layer-key" in sys.argv: tell(c, bytes.fromhex("f708090e01000000"))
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
