#!/bin/bash
# deploy_tools_0x4F.sh -- push snap/env tooling + rebuild p7b_bad_dump & p7b_tcp_sink_multi on the peer.
#   Run from Git Bash with:  PEER_PW=*** bash deploy_tools_0x4F.sh
#   (password is only ever taken from the environment; never written to disk)
set -u
P=/d/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p11_synfix_20261105
BIZ=/d/repo/XCKU5PMini/udp_hls_10g/_proj_pcie/p7b_biz
export MSYS_NO_PATHCONV=1 PYTHONIOENCODING=utf-8
SSH="/c/Users/zhxue/anaconda3/python.exe D:/repo/XCKU5PMini/udp_hls_10g/tools/peer_ssh.py"
[ -n "${PEER_PW:-}" ] || { echo "FATAL: PEER_PW required"; exit 3; }
$SSH --sudo "mkdir -p /tmp/p7b_biz && chmod 777 /tmp/p7b_biz"
$SSH --put "D:/repo/XCKU5PMini/udp_hls_10g/_proj_pcie/p7b_biz/p7b_snap.sh" /tmp/p7b_snap.sh
for f in p7b_io.h p7b_pattern.h p7b_tcp_sink_multi.cpp; do
  $SSH --put "D:/repo/XCKU5PMini/udp_hls_10g/_proj_pcie/p7b_biz/$f" "/tmp/p7b_biz/$f" || exit 1
done
$SSH --put "D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p11_synfix_20261105/occ_ab_20261130/tools/p7b_bad_dump.cpp" /tmp/p7b_biz/p7b_bad_dump.cpp || exit 1
$SSH --put "D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p11_synfix_20261105/env_setup_cableswap.sh" /tmp/env_setup_cableswap.sh || exit 1
$SSH --put "D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p11_synfix_20261105/meas_0x4F_board.sh" /tmp/meas_0x4F_board.sh || exit 1
$SSH --sudo "chmod +x /tmp/p7b_snap.sh /tmp/env_setup_cableswap.sh /tmp/meas_0x4F_board.sh; cd /tmp/p7b_biz && g++ -O3 -pthread -o p7b_bad_dump p7b_bad_dump.cpp && g++ -O3 -pthread -o p7b_tcp_sink_multi p7b_tcp_sink_multi.cpp && ls -l p7b_bad_dump p7b_tcp_sink_multi && md5sum p7b_io.h p7b_pattern.h /tmp/p7b_snap.sh"
echo DEPLOY_DONE
