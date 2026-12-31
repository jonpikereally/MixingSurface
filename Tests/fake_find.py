#!/usr/bin/env python3
"""Answers the network search like two SQs and a CQ would, for the tests.

  python3 -I fake_find.py [port] [--log FILE]

Every question is logged; one it doesn't know is logged as BAD.
"""
import socket, struct, sys, threading

port = int(sys.argv[1]) if len(sys.argv) > 1 else 51320
log = open(sys.argv[sys.argv.index("--log") + 1], "w", buffering=1) if "--log" in sys.argv else None

def encode_name(name):
    out = b""
    for label in name.strip(".").split("."):
        b = label.encode("utf-8")
        out += bytes([len(b)]) + b
    return out + b"\x00"

def mdns_reply():
    inst = "dMix128 NMOS Node on test._nmos-node._tcp.local."
    svc = "_nmos-node._tcp.local."
    host = "dmix-test.local."
    hdr = struct.pack("!HHHHHH", 0, 0x8400, 0, 1, 0, 2)
    ans = encode_name(svc) + struct.pack("!HHI", 12, 0x8001, 120)
    rd = encode_name(inst)
    ans += struct.pack("!H", len(rd)) + rd
    srv_rd = struct.pack("!HHH", 0, 0, 80) + encode_name(host)
    add1 = encode_name(inst) + struct.pack("!HHIH", 33, 0x8001, 120, len(srv_rd)) + srv_rd
    add2 = encode_name(host) + struct.pack("!HHIH", 1, 0x8001, 120, 4) + socket.inet_aton("127.0.0.1")
    return hdr + ans + add1 + add2

def serve_mdns():
    ms = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    ms.bind(("127.0.0.1", port + 2))
    while True:
        q, who = ms.recvfrom(2048)
        if b"_nmos-node" in q:
            ms.sendto(mdns_reply(), who)

threading.Thread(target=serve_mdns, daemon=True).start()

s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", port))
asked = {}
while True:
    q, who = s.recvfrom(2048)
    asked[q] = asked.get(q, 0) + 1
    if log: log.write(f"{'ASKED' if q in (b'SQ Find', b'CQ Find') else 'BAD'} {q}\n")
    if q == b"SQ Find" and asked[q] > 1: s.sendto(b"Stage SQ\0\0\0", who)        # the first question got lost
    if q == b"CQ Find": s.sendto(b"\0", who); s.sendto(b"CQ18T_0001\0", who); s.sendto(b"CQ18T_0001\0", who)
