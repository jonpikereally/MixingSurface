#!/usr/bin/env python3
"""A pretend SQ for tests and for trying the Extender without a mixer.

Written from the SQ MIDI Protocol document on its own, not from the app's code,
so a shared mistake is less likely. Answers 'get' messages, keeps levels, mutes
and pans, and echoes nothing for 'set' messages (the document doesn't say
whether the real mixer does).

  python3 -I fake_sq.py [port] [linear|audio] [--echo] [--log FILE]

Lines typed on stdin act like somebody at the mixer:
  set MSB LSB COARSE FINE    (hex) change a value and announce it
  scene                      send a program change
  drop                       close the connection
  mute-me / talk             stop / start answering
"""
import socket, sys, threading, time

args = [a for a in sys.argv[1:] if not a.startswith("--")]
port = int(args[0]) if args else 51325
law = args[1] if len(args) > 1 else "linear"
echo = "--echo" in sys.argv
log = open(sys.argv[sys.argv.index("--log") + 1], "w", buffering=1) if "--log" in sys.argv else None
ZERO_DB = {"linear": (0x76, 0x5C), "audio": (0x62, 0x00)}[law]
MINUS_20 = {"linear": (0x63, 0x49), "audio": (0x2E, 0x40)}[law]

def start_value(msb, lsb):
    if msb in (0, 2, 4): return (0, 0)                     # mutes: off
    if 0x50 <= msb <= 0x5F: return (0x3F, 0x7F)            # pans: centre
    if msb == 0x4F: return ZERO_DB                         # outputs and DCAs
    if 0x40 <= msb <= 0x4E: return MINUS_20 if lsb % 2 else ZERO_DB
    return None
values = {}
state = {"conn": None, "talk": True}

def say(msb, lsb, v):
    c = state["conn"]
    if c and state["talk"]:
        try: c.sendall(bytes([0xB0, 0x63, msb, 0xB0, 0x62, lsb, 0xB0, 0x06, v[0], 0xB0, 0x26, v[1]]))
        except OSError: pass

def note(s):
    if log: log.write(s + "\n")

def serve(c):
    msb = lsb = coarse = None
    buf = b""
    while True:
        try: d = c.recv(4096)
        except OSError: return
        if not d: return
        buf += d
        while len(buf) >= 3:
            if buf[0] & 0x80 == 0: note("BAD running status"); buf = buf[1:]; continue
            s, a, b = buf[0], buf[1], buf[2]; buf = buf[3:]
            if s in (0x90, 0x80): note(f"NOTE {s:02X} {a:02X} {b:02X}"); continue
            if s != 0xB0: note(f"OTHER {s:02X} {a:02X} {b:02X}"); continue
            if a == 0x63: msb = b
            elif a == 0x62: lsb = b
            elif a == 0x06: coarse = b
            elif a == 0x26:
                v = (coarse, b)
                if law == "audio" and 0x40 <= msb <= 0x4F: v = (coarse, b & 0x40)
                values[(msb, lsb)] = v
                note(f"SET {msb:02X} {lsb:02X} {v[0]:02X} {v[1]:02X}")
                if echo: say(msb, lsb, v)
            elif a == 0x60 and b == 0x7F:
                note(f"GET {msb:02X} {lsb:02X}")
                v = values.get((msb, lsb)) or start_value(msb, lsb)
                if v is None: note(f"UNKNOWN {msb:02X} {lsb:02X}")
                else: say(msb, lsb, v)

def stdin_loop():
    for line in sys.stdin:
        p = line.split()
        if not p: continue
        if p[0] == "set":
            m, l, a, b = (int(x, 16) for x in p[1:5])
            values[(m, l)] = (a, b); say(m, l, (a, b))
        elif p[0] == "scene" and state["conn"]: state["conn"].sendall(bytes([0xC0, 0x05]))
        elif p[0] == "drop" and state["conn"]: state["conn"].shutdown(socket.SHUT_RDWR)
        elif p[0] == "mute-me": state["talk"] = False
        elif p[0] == "talk": state["talk"] = True

threading.Thread(target=stdin_loop, daemon=True).start()
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", port)); s.listen(1)
print(f"pretend SQ on 127.0.0.1:{port}, {law} taper", flush=True)
while True:
    c, _ = s.accept()
    c.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    state["conn"] = c; note("CONNECTED"); serve(c); state["conn"] = None; note("CLOSED"); c.close()
