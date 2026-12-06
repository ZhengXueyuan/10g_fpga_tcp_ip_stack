// p7b_bad_dump_v2.cpp -- p7b_bad_dump + PREVIOUS-SESSION search window (A3/H2, 2026-12-06)
//
// Change vs p7b_bad_dump.cpp (only addition):
//   --prev-bytes N  => at the first mismatch, ALSO search the pattern stream around
//                      byte offset N (the byte count of the *previous* session on the
//                      same sink).  H2 says the new connection may see the tail of the
//                      old session's stream at its offset 0; that tail lives near N,
//                      not near the new connection's own offset.
//   --win-prev W    => half-window around N (default 1048576).
// Output line: BADDMP_PREV base=<start> best_off=<abs offset> best_len=<prefix> (prev_bytes=N win=W)
//
// Everything else is byte-identical in behaviour: first-mismatch dump, DOWN shift
// search, UP shift search, exit 0 regardless of mismatch (diagnostic only).
//
// usage: p7b_bad_dump_v2 [--host H] [--port P] [--maxbytes B] [--send-bytes B]
//                         [--rcvbuf B] [--dump-len N] [--win-down N] [--win-up N]
//                         [--prev-bytes N] [--win-prev W]
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <vector>
#include <string>
#include <unistd.h>
#include <sys/socket.h>
#include <poll.h>
#include "p7b_io.h"
#include "p7b_pattern.h"

static void hexdump(const char *tag, const uint8_t *p, int n) {
    printf("%s=", tag);
    for (int i = 0; i < n; i++) printf("%02x", p[i]);
    printf("\n");
}

// Return best shift (relative to window start) and prefix match length.
static int best_shift(const uint8_t *actual, int alen, const uint8_t *win, int wlen, int maxlen, int *plen) {
    int best = -1, bl = 0;
    int lim = wlen - maxlen;
    for (int sh = 0; sh <= lim; sh++) {
        int l = 0;
        while (l < maxlen && actual[l] == win[sh + l]) l++;
        if (l > bl) { bl = l; best = sh; if (l == maxlen) break; }
    }
    *plen = bl;
    return best;
}

static void dump_event(long long first, const uint8_t *act, int alen, int dumplen,
                       long long win_down, long long sent, long long win_up,
                       long long prev_bytes, long long win_prev) {
    int dl = dumplen < alen ? dumplen : alen;
    printf("BADDMP at=%lld avail=%d\n", first, alen);
    hexdump("BADDMP_ACTUAL", act, dl);
    {
        P7bPat e(first);
        std::vector<uint8_t> ex(dl);
        e.fill(ex.data(), (size_t)dl);
        hexdump("BADDMP_EXPECT", ex.data(), dl);
    }
    // Downlink own-stream shift search: window [first-win_down, first+win_down]
    {
        long long base = first - win_down; if (base < 0) base = 0;
        int wl = (int)((first - base) + win_down + dl);
        std::vector<uint8_t> w(wl);
        P7bPat g(base);
        g.fill(w.data(), (size_t)wl);
        int pl = 0;
        int sh = best_shift(act, alen, w.data(), wl, dl < 24 ? dl : 24, &pl);
        printf("BADDMP_DOWN best_off=%lld best_len=%d (correct_pos=%lld)\n",
               base + sh, pl, first);
    }
    // Uplink shift search: only near bytes already uploaded.
    if (sent > 0) {
        long long base = sent - win_up; if (base < 0) base = 0;
        long long tail = sent - base + win_up + dl;
        std::vector<uint8_t> w((size_t)tail);
        P7bPat u(base);
        u.fill(w.data(), (size_t)tail);
        int pl = 0;
        int sh = best_shift(act, alen, w.data(), (int)tail, dl < 24 ? dl : 24, &pl);
        printf("BADDMP_UP best_off=%lld best_len=%d (sent=%lld)\n", base + sh, pl, sent);
    }
    // H2 discriminator: is the bad block the tail of the PREVIOUS session's stream?
    if (prev_bytes >= 0) {
        long long base = prev_bytes - win_prev; if (base < 0) base = 0;
        long long wl = (prev_bytes - base) + win_prev + dl;
        std::vector<uint8_t> w((size_t)wl);
        P7bPat p(base);
        p.fill(w.data(), (size_t)wl);
        int pl = 0;
        int sh = best_shift(act, alen, w.data(), (int)wl, dl < 24 ? dl : 24, &pl);
        printf("BADDMP_PREV base=%lld best_off=%lld best_len=%d (prev_bytes=%lld win=%lld)\n",
               base, base + sh, pl, prev_bytes, win_prev);
    }
}

int main(int argc, char **argv) {
    const char *host = "192.168.100.2";
    int port = 8080;
    long long maxbytes = 134217728LL;
    long long send_bytes = 0;
    int rcvbuf = 1048576;
    int dumplen = 64;
    long long win_down = 8192;
    long long win_up = 1048576;
    long long prev_bytes = -1;
    long long win_prev = 1048576;

    for (int i = 1; i < argc; i++) {
        const char *k = argv[i];
        auto nxt = [&]() -> const char * { return (i + 1 < argc) ? argv[++i] : ""; };
        if (!strcmp(k, "--host")) host = nxt();
        else if (!strcmp(k, "--port")) port = atoi(nxt());
        else if (!strcmp(k, "--maxbytes")) maxbytes = atoll(nxt());
        else if (!strcmp(k, "--send-bytes")) send_bytes = atoll(nxt());
        else if (!strcmp(k, "--rcvbuf")) rcvbuf = atoi(nxt());
        else if (!strcmp(k, "--dump-len")) dumplen = atoi(nxt());
        else if (!strcmp(k, "--win-down")) win_down = atoll(nxt());
        else if (!strcmp(k, "--win-up")) win_up = atoll(nxt());
        else if (!strcmp(k, "--prev-bytes")) prev_bytes = atoll(nxt());
        else if (!strcmp(k, "--win-prev")) win_prev = atoll(nxt());
        else { fprintf(stderr, "bad arg %s\n", k); return 2; }
    }
    printf("BADDMP_BEGIN host=%s port=%d maxbytes=%lld send_bytes=%lld rcvbuf=%d dumplen=%d win_down=%lld win_up=%lld prev_bytes=%lld win_prev=%lld\n",
           host, port, maxbytes, send_bytes, rcvbuf, dumplen, win_down, win_up, prev_bytes, win_prev);

    int why = 0;
    int fd = p7b_io_connect_to_rcvbuf(host, port, 5, rcvbuf, &why);
    if (fd < 0) { printf("CONNECT_FAIL why=%d\n", why); return 2; }
    p7b_io_set_nonblock(fd);

    P7bPat rx(0), tx(0);
    std::vector<uint8_t> buf(65536), sbuf(65536);
    size_t sp = 0, chunk = 0;         // ppos-send state
    long long got = 0, sent = 0, first = -1, mism = 0;
    int dumped = 0;
    double t0 = p7b_io_now_s();
    double deadline = t0 + 30.0;
    bool sending = send_bytes > 0;

    while (got < maxbytes && p7b_io_now_s() < deadline) {
        struct pollfd pf;
        pf.fd = fd;
        pf.events = (short)(POLLIN | (sending && sent < send_bytes ? POLLOUT : 0));
        pf.revents = 0;
        int pr = poll(&pf, 1, 500);
        if (pr <= 0) continue;
        if ((pf.revents & POLLOUT) && sending && sent < send_bytes) {
            if (sp == 0) {
                long long rem = send_bytes - sent;
                chunk = rem < (long long)sbuf.size() ? (size_t)rem : sbuf.size();
                tx.fill(sbuf.data(), chunk);
                sp = chunk;
            }
            ssize_t n = send(fd, sbuf.data() + (chunk - sp), sp, MSG_NOSIGNAL);
            if (n > 0) { sp -= (size_t)n; sent += n; }
        }
        if (pf.revents & (POLLIN | POLLERR | POLLHUP)) {
            ssize_t n = recv(fd, buf.data(), buf.size(), 0);
            if (n <= 0) break;
            for (ssize_t k = 0; k < n; k++) {
                uint8_t e = rx.next();
                if (buf[k] != e) {
                    mism++;
                    if (first < 0) {
                        first = got + k;
                        if (!dumped) {
                            dumped = 1;
                            dump_event(first, buf.data() + k, (int)(n - k), dumplen,
                                       win_down, sent, win_up, prev_bytes, win_prev);
                        }
                    }
                }
            }
            got += n;
        }
    }
    double wall = p7b_io_now_s() - t0;
    printf("BADDMP_END got=%lld mism=%lld first=%lld sent=%lld wall=%.3f\n",
           got, mism, first, sent, wall);
    close(fd);
    return 0;
}
