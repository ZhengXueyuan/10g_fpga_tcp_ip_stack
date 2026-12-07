#!/usr/bin/env python3
# a1_meas_analyze2.py -- W55..W60 series for the 0x5F measurement build.
#   W55=stat_retx W56=snd_una W57=retx_hi W58=retx_active W59=snd_nxt W60=snd_wnd
import sys, glob, os, re
def getw(path, w):
    try:
        for line in open(path, 'r', errors='replace'):
            m = re.match(r'^%s\s+0x[0-9a-fA-F]+\s+\S+\s+(0x[0-9a-fA-F]{8})' % w, line)
            if m:
                return int(m.group(1), 16)
    except OSError:
        pass
    return None
def main():
    d = sys.argv[1]; tag = sys.argv[2] if len(sys.argv) > 2 else 'A'
    files = sorted(glob.glob(os.path.join(d, 'snap_%s_*.log' % tag)),
                   key=lambda p: int(re.search(r'_(\d+)\.log$', p).group(1)))
    print('i  W55(retx)  W56(snd_una)  W57(retx_hi) W58(act)  W59(snd_nxt)  W60(snd_wnd)  inflight(nxt-una)')
    for p in files:
        i = int(re.search(r'_(\d+)\.log$', p).group(1))
        v = {w: getw(p, w) for w in ('W55','W56','W57','W58','W59','W60')}
        if v['W59'] is None: continue
        inf = (v['W59'] - v['W56']) & 0xFFFFFFFF
        if inf >= (1<<31): inf -= (1<<32)
        print('%3d %8d   %08x      %08x     %d      %08x      %6d       %d' %
              (i, v['W55'], v['W56'], v['W57'], v['W58'], v['W59'], v['W60'], inf))
if __name__ == '__main__':
    main()
