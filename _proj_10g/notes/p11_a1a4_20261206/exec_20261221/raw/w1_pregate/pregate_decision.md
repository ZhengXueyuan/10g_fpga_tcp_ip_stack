# W1 pre-gate decision (independent evaluator)

time: 2026-12-21 00:57:01
orig_dir: `D:\p11_isolated\w1_gate_orig_20261220_234351`
w1_dir: `D:\p11_isolated\w1_gate_w1_20261220_234351`
w1 tcp_rx sha256: `fcc1575249eb87a81a3ca67350cdd053d76afb0a6a76e618b77e736d6890b744`

## Gate results
- `rfcseq_orig`: rc=0 ok=True
- `rfcseq_w1`: rc=0 ok=True
- `cfg_hold_orig`: rc=0 ok=True
- `cfg_hold_w1`: rc=0 ok=True
- `sndwnd_orig`: rc=0 ok=True
- `sndwnd_w1`: rc=0 ok=True
- `p3sim`: rc_orig=1 rc_w1=1 resp_equal_frozen=True sig_equal=True
- `tx_ovl`: WAIVED_BASELINE_GATE_BROKEN (NOT PASS) ; waiver_ok=True (rc=1/1, mutgen_fail=9/9, anchors=['mut_c1', 'mut_c2', 'mut_c3', 'mut_c7', 'mut_c8', 'mut_f1', 'mut_k1', 'mut_k2', 'mut_s0b'], dryrun_fail=9)
- `matrix_orig`: rc=1 gates_stdout=41 gates_mlog=41 failed=1 run=('41', '41') frozen=True scanlog_ok=41 p4guard_fail=0 midrun_clean=True
- `matrix_w1`: rc=1 gates_stdout=41 gates_mlog=41 failed=1 run=('41', '41') frozen=True scanlog_ok=41 p4guard_fail=0 midrun_clean=True
- sentinel hits: {}
- swc gate re-run after restoring LF HEAD blob (autocrlf clone artifact): orig/w1 rc=0 + `P9-SWC-GATE: PASS`; override applied to both matrix gate tables

## Decision
**proceed_to_M = True**
no blockers; per plan §8.8 C proceed to build M (0x6A) in isolated clone.
