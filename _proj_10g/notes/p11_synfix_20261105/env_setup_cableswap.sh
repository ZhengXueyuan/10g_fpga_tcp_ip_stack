#!/bin/bash
# env_setup_cableswap.sh -- 2026-11-28: netns with the two 10G interfaces SWAPPED.
#
# WHY: after the 2026-11-28 remote-system upgrade the two AOC cables are physically
# crossed relative to the 2026-11-08 topology.  Board-side counter evidence
# (0x40, fresh burn, both carriers=1):
#   * ARP for .4 sent from enp1s0f0np0 (nsb) increments W0  (ch1/J8 RX)  => that cable lands on J8
#   * ARP for .2 sent from enp1s0f1np1 (nsa) increments W79 (ch0/J7 RX)  => that cable lands on J7
#   * design constants (board/wrapper_p4.v:313-314): .2 = ch1/J8, .4 = ch0/J7
#   => enp1s0f0np0 reaches .2, enp1s0f1np1 reaches .4  (swapped vs. the archived recipe)
# Verified: with this mapping a 64 KB TCP transfer passes on BOTH ports (mism_bytes=0).
#
# This script keeps the SCRIPT-LEVEL semantics unchanged:
#   nsa  == the namespace that reaches 192.168.100.2  (now enp1s0f0np0)
#   nsb  == the namespace that reaches 192.168.100.4  (now enp1s0f1np1)
# If the cables are re-seated to the 2026-11-08 topology, go back to b0_env_setup_0x36.sh.
set -u
I_A=enp1s0f0np0   # reaches .2 (ch1/J8)
I_B=enp1s0f1np1   # reaches .4 (ch0/J7)
echo "=== ENV_SETUP_CABLESWAP_BEGIN $(date +%s.%N) $(date)"
nmcli device set $I_A managed no 2>&1 | sed 's/^/NM: /'
nmcli device set $I_B managed no 2>&1 | sed 's/^/NM: /'
ip link set $I_A down 2>&1
ip link set $I_B down 2>&1
ip netns delete nsa 2>/dev/null; ip netns delete nsb 2>/dev/null
sleep 1
ip netns add nsa; ip netns add nsb
for try in 1 2 3; do ip link set $I_A netns nsa 2>/dev/null && break; sleep 1; done
echo "MOVE_${I_A}_RC=$?"
for try in 1 2 3; do ip link set $I_B netns nsb 2>/dev/null && break; sleep 1; done
echo "MOVE_${I_B}_RC=$?"
ip -n nsa addr add 192.168.100.1/32 dev $I_A
ip -n nsb addr add 192.168.100.101/32 dev $I_B
ip -n nsa link set $I_A up
ip -n nsb link set $I_B up
ip -n nsa route add 192.168.100.2/32 dev $I_A
ip -n nsb route add 192.168.100.4/32 dev $I_B
ip netns exec nsa sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.$I_A.rp_filter=0 net.ipv4.conf.$I_A.arp_ignore=1 net.ipv4.conf.$I_A.arp_announce=2
ip netns exec nsb sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.$I_B.rp_filter=0 net.ipv4.conf.$I_B.arp_ignore=1 net.ipv4.conf.$I_B.arp_announce=2
ip netns exec nsa ethtool -C $I_A adaptive-rx off rx-usecs 0 2>&1 | sed 's/^/ETHTOOL_A: /'
ip netns exec nsb ethtool -C $I_B adaptive-rx off rx-usecs 0 2>&1 | sed 's/^/ETHTOOL_B: /'
sleep 4

echo "--- real ARP priming (no static neigh) ---"
ip netns exec nsa ip neigh del 192.168.100.2 dev $I_A 2>/dev/null
ip netns exec nsb ip neigh del 192.168.100.4 dev $I_B 2>/dev/null
ip netns exec nsa ping -c 2 -W 1 -I $I_A 192.168.100.2 2>&1 | tail -3
ip netns exec nsb ping -c 2 -W 1 -I $I_B 192.168.100.4 2>&1 | tail -3

echo "--- static neighbours for wrong-port controls (board MAC) ---"
ip -n nsa neigh replace 192.168.100.4 lladdr 00:0a:35:01:fe:c0 nud permanent dev $I_A
ip -n nsb neigh replace 192.168.100.2 lladdr 00:0a:35:01:fe:c0 nud permanent dev $I_B

echo "--- nsa (-> .2) ---"
ip netns exec nsa ip -br addr show
ip netns exec nsa ip route show
ip netns exec nsa ip neigh show
echo -n "NSA_CARRIER="; ip netns exec nsa cat /sys/class/net/$I_A/carrier 2>&1
echo -n "NSA_SPEED="; ip netns exec nsa cat /sys/class/net/$I_A/speed 2>&1
echo "--- nsb (-> .4) ---"
ip netns exec nsb ip -br addr show
ip netns exec nsb ip route show
ip netns exec nsb ip neigh show
echo -n "NSB_CARRIER="; ip netns exec nsb cat /sys/class/net/$I_B/carrier 2>&1
echo -n "NSB_SPEED="; ip netns exec nsb cat /sys/class/net/$I_B/speed 2>&1
echo "=== ENV_SETUP_CABLESWAP_END $(date +%s.%N) ==="
