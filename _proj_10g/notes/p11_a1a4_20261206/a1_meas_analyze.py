#!/usr/bin/env python3
# a1_meas_analyze.py -- summarize W55..W60 from a1_meas_run.sh snapshot dir.
#   W55 = stat_retx ; W57 = span_max ; W58 = whi_skip ; W59 = ringovf ;
#   W60 = {16'd0, inflight_max}   (0x5E measurement build semantics)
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
    d = sys.argv[1]
    tag = sys.argv[2] if len(sys.argv) > 2 else 'A'
    files = sorted(glob.glob(os.path.join(d, 'snap_%s_*.log' % tag)),
                   key=lambda p: int(re.search(r'_(\d+)\.log$', p).group(1)))
    base = os.path.join(d, 'snap_%s_1.log' % tag)
    b55 = getw(base, 'W55') or 0
    b57 = getw(base, 'W57') or 0
    b58 = getw(base, 'W58') or 0
    b59 = getw(base, 'W59') or 0
    b60 = getw(base, 'W60') or 0
    print('tag=%s n=%d  baseline W55=%d W57=%d W58=%d W59=%d W60=%d' %
          (tag, len(files), b55, b57, b58, b59, b60))
    print('  i  W55(retx)  dW55   W57(spanmax)  dW57   W58(whiskip) W59(ringovf) W60(infmax)')
    for p in files:
        i = int(re.search(r'_(\d+)\.log$', p).group(1))
        w55 = getw(p, 'W55'); w57 = getw(p, 'W57'); w58 = getw(p, 'W58')
        w59 = getw(p, 'W59'); w60 = getw(p, 'W60')
        if w57 is not None:
            print('%3d  %9d %+6d  %12d %+6d  %6d  %6d  %6d' %
                  (i, w55, (w55 - b55) & 0xFFFFFFFF, w57, (w57 - b57) & 0xFFFFFFFF,
                   w58, w59, w60))

if __name__ == '__main__':
    main()
