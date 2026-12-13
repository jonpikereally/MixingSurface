#!/usr/bin/env python3
"""A pretend CQ for the mixer's own protocol (TCP 51326).

Written from PROTOCOL.md, not from the app's code. It's strict: anything but
the known read requests and a channel's settings within their range is logged as
WRITE (so is anything sent to an output's compressor), and test.sh fails if that ever happens. Like the real one it takes one
app at a time, says nothing about changes unless asked to with 0B, and doesn't
repeat a change to whoever made it. This one also hangs up on an app that stops
saying it's there by UDP, which nobody has seen a real one do.

  python3 -I fake_cq_native.py [port] [--size N] [--taken] [--reset] [--log FILE]

Switching a compressor makes somebody at the mixer switch that input's gate on.
--taken refuses everybody; --reset does it by hanging up without a word.
Levels and mutes agree with fake_mixer.py --cq.
"""
import os, select, socket, struct, sys, threading, time

def opt(name, default=None): return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default
port = int(sys.argv[1]) if len(sys.argv) > 1 and sys.argv[1].isdigit() else 51326
SIZE = int(opt("--size", 42824))
log = open(opt("--log", os.devnull), "w", buffering=1)

def msg(kind, body=b""): return struct.pack("<BBI", 0x7F, kind, len(body)) + body

# code and index: name in the log, where it is, what it starts as, lowest and highest
CONTROLS = {
    "0c0c0c00": ("HPF", 103, 0, 0, 1), "0c0c0d00": ("HPF-FREQ", 100, 0x5396, 10699, 41315),
    "0d0d0c00": ("GATE", 133, 0, 0, 1), "0d0d0e00": ("GATE-THR", 110, 0x6200, 0x3800, 0x9200), "0d0d0f00": ("GATE-DEPTH", 112, 37888, 32768, 48128),
    "0d0d1000": ("GATE-ATT", 104, 12966, 10123, 32633), "0d0d1100": ("GATE-REL", 106, 31584, 23832, 35747), "0d0d1200": ("GATE-HOLD", 108, 30840, 23832, 39912),
    "10100c00": ("COMP", 226, 0, 0, 1), "10100e00": ("COMP-THR", 192, 0x7A00, 0x5200, 0x9200), "10100f00": ("RATIO", 196, 20, 0, 40),
    "10101000": ("MAKE-UP", 194, 32768, 32768, 37376), "10101100": ("COMP-ATT", 188, 21823, 8801, 32633), "10101200": ("COMP-REL", 190, 31374, 27996, 37541),
}
for i, hz in enumerate((0x4797, 0x6811, 0xA72E, 0xCB30)):
    CONTROLS |= {f"0f0f0c{i:02x}": (f"EQ{i + 1}-GAIN", 136 + 6 * i, 0x8000, 0x7100, 0x8F00), f"0f0f0d{i:02x}": (f"EQ{i + 1}-FREQ", 138 + 6 * i, hz, 10699, 56623),
                 f"0f0f0e{i:02x}": (f"EQ{i + 1}-WIDTH", 140 + 6 * i, 16, 1, 25)}
CONTROLS |= {"0f0f1000": ("EQ", 185, 1, 0, 1), "0f0f0f00": ("EQ1-SHAPE", 141, 0, 0, 11), "0f0f0f03": ("EQ4-SHAPE", 159, 0, 0, 10)}
SHAPES = {"EQ1-SHAPE": (0, 6, 11), "EQ4-SHAPE": (0, 7, 10)}
def known(place, code):
    """The EQ of an output or main has messages of its own, for the same bytes. Nobody touches an output's compressor."""
    if place < 16: return code if code[2:4] != "28" else None
    if place == 0x38 and code[:2] == "10": return code
    if place not in (*range(0x30, 0x36), 0x38) or code[:4] != "2828": return None
    return "0f0f1000" if code == "28281600" else None if code[4:6] == "10" else "0f0f" + code[4:]
changed, lock, inside = {(0, "0c0c0c00"): 1, (0x30, "10100c00"): 1}, threading.Lock(), []        # input 1's high-pass and output 1's compressor start on
SOLO_PLACES = set(range(16)) | {0x18, 0x1A, 0x1C, 0x1E, 0x20, 0x21, 0x22, 0x23, 0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x38}
solos = {int(opt("--solo"), 16)} if opt("--solo") else set()
NAMES = {0: b"Kick", 2: b"Sax  ", 0x18: b"ST IN", 0x1C: b"USB", 0x1E: b"BT", 0x30: b"Wedge", 0x38: b"Main"}

def everything():
    b = bytearray(42824)
    for p in range(0x44):
        at = 0x180 + p * 280
        b[at:at + len(NAMES.get(p, b""))] = NAMES.get(p, b"")
        b[at + 16:at + 21] = {0: b"\x05\0\0\0\x01", 2: b"\x02\0\0\0\x01"}.get(p, b"\x01\0\0\0\0")       # input 1 is blue
        b[at + 279] = 0x80
        for code, (_, offset, value, _, top) in CONTROLS.items():
            value = changed.get((p, code), value)
            b[at + offset:at + offset + (1 if top < 256 else 2)] = bytes([value]) if top < 256 else struct.pack("<H", value)
        quiet = p in range(16) and p % 2 or p in (0x21, 0x23)
        b[0x4D9C + p * 168 + 48:0x4D9C + p * 168 + 50] = struct.pack("<H", 0x8000 - 20 * 256 if quiet else 0x8000)
    return bytes(b[:SIZE]) + bytes(max(0, SIZE - len(b)))

def serve(c):
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); u.bind(("127.0.0.1", 0)); u.setblocking(False)
    state = {"buf": b"", "alive": time.monotonic(), "ticks": 0, "changes": False, "gate": None, "port": 9}
    def tell(d):
        with lock: c.sendall(d)
    def idle():
        """What happens while nobody asks for anything."""
        try:
            while True:
                if u.recv(64) == msg(0x05): state["alive"] = time.monotonic(); log.write("ALIVE\n")
                else: log.write("WRITE by UDP\n")
        except BlockingIOError: pass
        if time.monotonic() - state["alive"] > 4: log.write("SILENT\n"); raise ConnectionError
        # Kind 17: level, something, gain reduction. Input 1 at -10, main at -21 and -20, the rest silent.
        v = [0x1200, 0x0000, 0x8013] * 126 + [0, 0]
        v[0], v[38 * 3], v[39 * 3] = (0x8000 - n * 256 for n in (10, 21, 20))
        # Kind 09: 404 values; FX 1 return at 298 and 299 (-21 and -20 dB).
        fx = [0x1200] * 404
        fx[298], fx[299] = 0x8000 - 21 * 256, 0x8000 - 20 * 256
        # Kind 0A: 92-byte live solo bitmask from byte 4.
        mask = bytearray(92)
        for p in list(solos): mask[4 + p // 8] |= 1 << (p % 8)
        for m in (msg(0x08, bytes(640)), msg(0x09, struct.pack("<404H", *fx)), msg(0x0A, bytes(mask)), msg(0x17, struct.pack("<380H", *v))): u.sendto(m, ("127.0.0.1", state["port"]))
        if not state["changes"]: return
        if state["gate"] is not None:
            p, state["gate"] = state["gate"], None
            changed[p, "0d0d0c00"] = 1; tell(bytes([0xF7, 0x3F, 0x0D, 0x0C, p, 0, 1, 0]))
        state["ticks"] += 1
        if state["ticks"] % 5 == 0: tell(msg(0x07, b"\x11\x12\x1C" + bytes(52)) + bytes.fromhex("f712002300000000aa") + bytes.fromhex("f719190e07000101"))
    def need(kinds):
        while True:
            buf = state["buf"]
            while len(buf) >= 6:
                if buf[0] == 0xF7:
                    if len(buf) < 8: break
                    m, buf = buf[:8], buf[8:]
                    if m[1:4] == b"\x17\x17\x0c" and m[4] in SOLO_PLACES and m[5:] == b"\0\0\0":
                        p = m[4]
                        if p in solos: solos.discard(p); log.write(f"SOLO {p:02X} 0\n")
                        else: solos.add(p); log.write(f"SOLO {p:02X} 1\n")
                        continue
                    code, place, value = m[1:4].hex() + f"{m[5]:02x}", m[4], m[6] | m[7] << 8
                    code = known(place, code)
                    name, _, _, low, high = CONTROLS.get(code, ("", 0, 0, 1, 0))
                    if low <= value <= high and value in SHAPES.get(name, (value,)):
                        changed[place, code] = value; log.write(f"SET {name} {place:02X} {value}\n")
                        if name == "COMP" and place < 16: state["gate"] = place
                    else: log.write("WRITE " + m.hex() + "\n")
                    continue
                if buf[0] != 0x7F: log.write("WRITE " + buf[:8].hex() + "\n"); raise ConnectionError
                kind, n = buf[1], struct.unpack("<I", buf[2:6])[0]
                if len(buf) < 6 + n: break
                body, buf = buf[6:6 + n], buf[6 + n:]
                if {0x00: 2, 0x01: 0, 0x0B: 8192, 0x0C: 2, 0x03: 0}.get(kind) != n: log.write(f"WRITE {kind:02X} {n}\n"); continue
                log.write(f"ASK {kind:02X}\n")
                if kind in kinds: state["buf"] = buf; return body
            state["buf"] = buf
            if select.select([c], [], [], 0.1)[0]:
                d = c.recv(65536)
                if not d: raise ConnectionError
                state["buf"] += d
            else: idle()
    joined = False
    try:
        state["port"] = struct.unpack("<H", need([0x00]))[0]; tell(msg(0x00, struct.pack("<H", u.getsockname()[1])))
        need([0x01]); tell(msg(0x02, bytes.fromhex("050102029810000000050000")))
        if "--reset" in sys.argv: return
        if need([0x0B]) == b"\xff" * 8192: state["changes"] = True
        assert need([0x0C]) == b"\x02\x00"
        if inside or "--taken" in sys.argv: log.write("REFUSED\n"); tell(msg(0x0D, b"\0\0")); return
        inside.append(c); joined = True
        tell(msg(0x0D, b"\x01\x00") + bytes.fromhex("f719190e05000102"))
        while True:
            need([0x03]); data = msg(0x04, everything())
            for i in range(0, len(data), 1337): tell(data[i:i + 1337])
    finally:
        u.close()
        if joined: inside.remove(c)

s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", port)); s.listen(4)
def client(c):
    log.write("CONNECTED\n")
    try: serve(c)
    except (ConnectionError, OSError): pass
    log.write("CLOSED\n"); c.close()
while True: threading.Thread(target=client, args=(s.accept()[0],), daemon=True).start()
