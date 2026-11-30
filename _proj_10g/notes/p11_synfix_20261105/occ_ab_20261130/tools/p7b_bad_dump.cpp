// p7b_bad_dump.cpp -- 单连接下行图案校验 + 首次失配的坏字节转储（2026-11-30）
//
// 目的：并发上行时，下行图案流偶发 ~162..5673 B 的"替换型"失配（长度守恒、之后重新
// 对齐；板内 app 上行校验 W97 全程干净）。本工具在**首次失配处**打印：
//   · 实际字节 vs 期望字节（同一偏移）；
//   · 下行流**移位搜索**：坏块是否等于同一下行流在另一个偏移处的图案（splice/相位）；
//   · 上行流移位搜索：坏块是否等于**本连接已上传字节**的图案（RX→TX 串流假设）。
// 只做诊断，不作判据；退出码 0 = 正常完成（无论是否有失配）。
//
// usage: p7b_bad_dump [--host H] [--port P] [--maxbytes B] [--send-bytes B]
//                      [--rcvbuf B] [--dump-len N] [--win-down N] [--win-up N]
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

// 返回最佳偏移（相对窗口起点）与前缀匹配长度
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
                       long long win_down, long long sent, long long win_up) {
    int dl = dumplen < alen ? dumplen : alen;
    printf("BADDMP at=%lld avail=%d\n", first, alen);
    hexdump("BADDMP_ACTUAL", act, dl);
    {
        P7bPat e(first);
        std::vector<uint8_t> ex(dl);
        e.fill(ex.data(), (size_t)dl);
        hexdump("BADDMP_EXPECT", ex.data(), dl);
    }
    // 下行流移位搜索：窗口 [first-win_down, first+win_down]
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
    // 上行流移位搜索：只搜已上传范围附近的窗口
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
        else { fprintf(stderr, "bad arg %s\n", k); return 2; }
    }
    printf("BADDMP_BEGIN host=%s port=%d maxbytes=%lld send_bytes=%lld rcvbuf=%d dumplen=%d win_down=%lld win_up=%lld\n",
           host, port, maxbytes, send_bytes, rcvbuf, dumplen, win_down, win_up);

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
            // ppos-send: a partial send() must NOT discard the rest of the chunk
            // (the earlier naive version dropped the remainder -> the peer's TCP
            // stream had holes -> the board's app RX checker saw a phase slip and
            // W54/W97 flagged ~16.5 MB per 16 MB upload.  Tool-side artifact.)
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
                                       win_down, sent, win_up);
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
