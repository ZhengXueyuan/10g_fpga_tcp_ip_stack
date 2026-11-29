#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""occ_ab_p0.py -- OCC A/B board arm, port0 (.2), DESIGN_OCC v5 protocol.

Runs ON THE PEER as root, inside netns nsa (sockets + tcpdump + /dev/xdma0_user).

Pre-registered discriminator (per DESIGN_OCC v5):
  stall the app RX (0x08 bit2=1), let conn0 fill the shared echo FIFO until
  W62 >= 12288, then read the board's advertised receive window per connection
  from board->peer frames (data frames and window-update ACKs both carry it).
  OCC=0 arm (0x4A): all connections' fq = winq - occ_global => windows ~0.
  OCC=1 arm (0x4B): conn0 window ~0, conn1..7 windows ~winq (12 KB).
Secondary witness: 1-byte probe fate on conn1..7 (TIOCOUTQ 1 -> 0 = went out
and was ACKed; stays 1 = blocked by a zero window).

usage: occ_ab_p0.py <expected_bid_hex> [fill_bytes]
"""
import os, socket, select, struct, subprocess, sys, time, fcntl

HOST = "192.168.100.2"
PORT = 8080
NC = 8
DEV = "/dev/xdma0_user"
A_BID, A_SCR, A_SNAP, A_W62, A_W97 = 0x04, 0x08, 0x18, 0x118, 0x1A4
TIOCOUTQ = 0x5411

fd = os.open(DEV, os.O_RDWR)


def rd(a):
    return struct.unpack("<I", os.pread(fd, 4, a))[0]


def wr(a, v):
    os.pwrite(fd, struct.pack("<I", v), a)


def snap():
    wr(A_SNAP, 1)
    time.sleep(0.05)


def cap(path, secs):
    # tcpdump refuses to overwrite an existing savefile (drops to user tcpdump
    # then gets EACCES on a root-created file); silently reusing the old pcap
    # produced a stale-evidence run on 2026-11-30.  Always unlink first and keep
    # stderr so a failed capture is loud.
    for q in (path, path + ".err"):
        try:
            os.unlink(q)
        except FileNotFoundError:
            pass
    err = open(path + ".err", "wb")
    return subprocess.Popen(
        ["timeout", "%.2f" % secs, "tcpdump", "-i", "any", "-nn", "-s", "96",
         "-w", path, "tcp and src host " + HOST],
        stdout=subprocess.DEVNULL, stderr=err)


def read_snap(addr):
    """Snapshot words are latched at a 0x18<-1 trigger; a bare read returns the
    value from the LAST trigger (stale).  Always trigger before reading."""
    snap()
    return rd(addr)


def outq(s):
    try:
        return struct.unpack("i", fcntl.ioctl(s.fileno(), TIOCOUTQ,
                                              struct.pack("i", 0)))[0]
    except OSError:
        return -1


def main():
    exp = int(sys.argv[1], 16) if len(sys.argv) > 1 else -1
    fill = int(sys.argv[2]) if len(sys.argv) > 2 else (1 << 20)

    bid = rd(A_BID)
    print("BID=0x%08x" % bid)
    if exp >= 0 and bid != exp:
        print("ARM_BID_FAIL want=0x%08x" % exp)
        return 3

    wr(A_SCR, 0)
    time.sleep(0.2)
    snap()
    print("W62_PRE=%d W97_PRE=0x%08x" % (rd(A_W62), rd(A_W97)))

    socks = []
    for _ in range(NC):
        s = socket.socket()
        s.setblocking(False)
        s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        s.connect_ex((HOST, PORT))
        socks.append(s)

    def drain(secs):
        tot = 0
        t0 = time.time()
        while time.time() - t0 < secs:
            r, _, _ = select.select(socks, [], [], 0.01)
            for s in r:
                while True:
                    try:
                        b = s.recv(262144)
                    except BlockingIOError:
                        break
                    except OSError:
                        break
                    if not b:
                        break
                    tot += len(b)
        return tot

    t0 = time.time()
    ok = [False] * NC
    while time.time() - t0 < 5.0 and not all(ok):
        drain(0.05)
        for i, s in enumerate(socks):
            if not ok[i] and s.getsockopt(socket.SOL_SOCKET, socket.SO_ERROR) == 0:
                ok[i] = True
    print("CONNECTED=%d/%d" % (sum(ok), NC))
    print("LPORT=" + ",".join(str(s.getsockname()[1]) for s in socks))
    if sum(ok) < NC:
        print("CONNECT_SHORT")
    base = drain(0.5)
    print("DRAIN_BASE_BYTES=%d" % base)

    p_base = cap("/tmp/occ_ab_p0_base.pcap", 0.5)
    drain(0.6)

    wr(A_SCR, 4)
    print("STALL_READ=0x%08x" % rd(A_SCR))

    s0 = socks[0]
    sent = 0
    chunk = b"\x5a" * 4096
    w62max = 0
    w_s = 0
    t_s = 0.0
    t0 = time.time()
    while time.time() - t0 < 4.0:
        drain(0.01)
        if sent < fill:
            try:
                sent += s0.send(chunk[:fill - sent])
            except BlockingIOError:
                pass
            except OSError as e:
                print("SEND0_ERR=%s" % e)
                break
        if time.time() - t_s > 0.25:
            w_s = read_snap(A_W62)
            t_s = time.time()
        w62max = max(w62max, w_s)
        if w_s >= 12288:
            break
    print("SENT0=%d W62_STALL=%d W62_MAX=%d" % (sent, read_snap(A_W62), w62max))
    time.sleep(0.2)
    print("W62_SETTLED=%d W97_STALL=0x%08x" % (read_snap(A_W62), read_snap(A_W97)))

    cap("/tmp/occ_ab_p0_stall.pcap", 0.8)
    drain(0.9)
    print("W62_AFTER_STALL_CAP=%d" % read_snap(A_W62))

    q_before = [outq(s) for s in socks]
    for i in range(1, NC):
        try:
            socks[i].send(b"P")
        except BlockingIOError:
            pass
        except OSError as e:
            print("PROBE%d_ERR=%s" % (i, e))
    time.sleep(0.05)
    q_after1 = [outq(s) for s in socks]
    p_probe = cap("/tmp/occ_ab_p0_probe.pcap", 1.0)
    drain(1.1)
    q_after2 = [outq(s) for s in socks]
    print("PROBE_OUTQ_BEFORE=" + ",".join(map(str, q_before)))
    print("PROBE_OUTQ_A1=" + ",".join(map(str, q_after1)))
    print("PROBE_OUTQ_A2=" + ",".join(map(str, q_after2)))

    wr(A_SCR, 0)
    print("RELEASE_READ=0x%08x" % rd(A_SCR))
    time.sleep(0.6)
    snap()
    print("W62_RELEASE=%d W97_RELEASE=0x%08x" % (read_snap(A_W62), read_snap(A_W97)))
    drain(0.6)

    for s in socks:
        s.close()
    for p in (p_base, p_probe):
        try:
            p.wait(timeout=5)
        except Exception:
            p.kill()
    for path in ("/tmp/occ_ab_p0_base.pcap", "/tmp/occ_ab_p0_stall.pcap",
                 "/tmp/occ_ab_p0_probe.pcap"):
        try:
            print("PCAPFILE %s size=%d mtime=%.0f" % (path, os.path.getsize(path),
                                                      os.path.getmtime(path)))
        except OSError as e:
            print("PCAPFILE_FAIL %s %s" % (path, e))
        try:
            e = open(path + ".err", "rb").read().decode("utf-8", "replace").strip()
            if e:
                print("PCAPERR %s: %s" % (path, e.replace("\n", " | ")))
        except OSError:
            pass
    print("DONE")
    return 0


if __name__ == "__main__":
    sys.exit(main())
