#!/usr/bin/env python3
"""A pretend X-Touch Extender on the network, in its SLAVE role.

Written from RFC 6295 and Apple's notes on its session protocol, not from the
app's code. It's strict: anything it doesn't expect is logged as BAD, and
test.sh fails if that happens.

  python3 -I fake_extender.py PORT [--log FILE]        (also uses PORT + 1)

Commands on standard input: off, on (the power switch), bye, refuse, accept,
touch N, lift N, fader N POSITION, lose (the next packet), twice (the last packet again),
many (several messages in one packet, with running status and a journal behind them).
"""
import os, select, socket, struct, sys, time

port = int(sys.argv[1])
log = open(sys.argv[sys.argv.index("--log") + 1] if "--log" in sys.argv else os.devnull, "w", buffering=1)
def say(*a): print(*a, file=log)

ME = 0x0E50C0DE
socks = []
for p in (port, port + 1):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", p)); socks.append(s)
control, data = socks
power, refuse, peer, joined, seq, last, lose = True, False, None, False, 65533, b"", False

def ticks(): return int(time.monotonic() * 10000)
def midi(body, journal=b""):
    """One packet. Its number wraps round past 65535 early on, as a real one does sooner or later."""
    global seq, last, lose
    seq = (seq + 1) & 0xFFFF
    flags = 0x40 if journal else 0
    head = bytes([flags | len(body)]) if len(body) < 16 else bytes([0x80 | flags | len(body) >> 8, len(body) & 0xFF])
    last = struct.pack(">BBHII", 0x80, 0x61, seq, ticks() & 0xFFFFFFFF, ME) + head + body + journal
    if lose: lose = False; return
    if power and joined: data.sendto(last, peer["data"])

def midi_list(b):
    """Splits a command section; raises if it isn't well formed."""
    n = b[0] & 0x0F; i = 1
    assert not b[0] & 0x40, "a journal was promised"
    assert not b[0] & 0x10, "phantom flag"
    if b[0] & 0x80: n = n << 8 | b[1]; i = 2
    assert len(b) == i + n, f"length {n} but {len(b) - i} bytes follow"
    assert n > 0, "empty"
    out, first = [], not b[0] & 0x20
    while i < len(b):
        if not first:
            while b[i] & 0x80: i += 1
            i += 1
        first = False
        st = b[i]; assert st & 0x80, f"no status at {i}"
        if st == 0xF0: e = b.index(0xF7, i) + 1
        else: e = i + (2 if 0xC0 <= st < 0xE0 else 3); assert st < 0xF0, "odd status"
        m = b[i:e]; assert len(m) == e - i and all(x < 0x80 for x in (m[1:-1] if st == 0xF0 else m[1:])), "data bytes"
        out.append(m); i = e
    return out

def heard(s, b, a):
    global peer, joined
    on_data = s is data
    if b[:2] == b"\xff\xff":
        kind = b[2:4]
        if kind == b"IN":
            version, token, ssrc = struct.unpack(">III", b[4:16])
            assert version == 2 and b[-1] == 0 and len(b) > 17, "invitation"
            if refuse: s.sendto(b"\xff\xffNO" + struct.pack(">III", 2, token, ME), a); say("REFUSED"); return
            if not on_data: peer = {"ssrc": ssrc, "token": token, "control": a}; joined = False
            else:
                assert peer and peer["ssrc"] == ssrc and peer["token"] == token, "data before control"
                assert a[1] == peer["control"][1] + 1, "the ports aren't next to each other"
                peer["data"] = a; joined = True
            s.sendto(b"\xff\xffOK" + struct.pack(">III", 2, token, ME) + b"X-TOUCH-\0", a)
            say("INVITED", "data" if on_data else "control")
        elif kind == b"CK":
            ssrc, count, t1, t2, t3 = struct.unpack(">IBxxxQQQ", b[4:]); assert on_data, "clock on the wrong port"
            if not joined or ssrc != peer["ssrc"]: return
            if count == 0: data.sendto(b"\xff\xffCK" + struct.pack(">IBxxxQQQ", ME, 1, t1, ticks(), 0), a); peer["t1"] = t1
            else: assert count == 2 and t1 == peer["t1"] and t3 >= t1, "clock"; say("CLOCK")
        elif kind == b"RS":
            ssrc, n = struct.unpack(">IHxx", b[4:]); assert not on_data and n == seq, f"receipt for {n}, sent {seq}"; say("RECEIPT")
        elif kind == b"BY":
            version, token, ssrc = struct.unpack(">III", b[4:]); assert version == 2, "goodbye"
            if peer and ssrc == peer["ssrc"] and token == peer["token"]: joined = False; say("GOODBYE")
        else: assert False, "unknown command"
        return
    v, kind, n, _, ssrc = struct.unpack(">BBHII", b[:12])
    assert on_data and v == 0x80 and kind & 0x7F == 0x61, "header"
    if not joined or ssrc != peer["ssrc"]: return
    assert "n" not in peer or n == (peer["n"] + 1) & 0xFFFF, "number"
    peer["n"] = n
    for m in midi_list(b[12:]): say("MIDI", m.hex(" "))

def command(c):
    global power, joined, peer, refuse, lose
    if c[0] == "off": power, joined, peer = False, False, None
    elif c[0] == "on": power = True
    elif c[0] == "bye":
        if joined: control.sendto(b"\xff\xffBY" + struct.pack(">III", 2, peer["token"], ME), peer["control"]); joined = False
    elif c[0] in ("refuse", "accept"): refuse = c[0] == "refuse"
    elif c[0] == "touch": midi(bytes([0x90, 104 + int(c[1]), 127]))
    elif c[0] == "lift": midi(bytes([0x90, 104 + int(c[1]), 0]))
    elif c[0] == "fader": midi(bytes([0xE0 + int(c[1]), int(c[2]) & 127, int(c[2]) >> 7]))
    elif c[0] == "lose": lose = True
    elif c[0] == "twice": data.sendto(last, peer["data"])
    elif c[0] == "many": midi(bytes([0xE2, 0, 1, 0x81, 0x00, 0, 2, 0, 0x90, 106, 127, 0, 106, 0, 0, 0xF0, 0, 0, 0x66, 0x15, 1, 0xF7, 0, 0xB0, 17, 65]), b"\x20\x00\x01\x00")

typed = b""
while True:
    for s in select.select([sys.stdin, control, data], [], [])[0]:
        if s is not sys.stdin:
            b, a = s.recvfrom(4096)
            if not power: continue
            try: heard(s, b, a)
            except (AssertionError, IndexError, ValueError, struct.error) as e: say("BAD", e, b.hex(" "))
            continue
        typed += os.read(0, 4096) or sys.exit() or b""
        *whole, typed = typed.split(b"\n")
        for line in whole: command(line.decode().split())
