ABORTED PIPELINE ATTEMPT (2026-12-20 23:15:09 -> stopped ~23:16 on user order)
=========================================================================
Why here: user issued "先不要开工，我们先把文档弄清楚" right after pipeline start.
Action taken: TaskStop on background task bash-s60tq1vv, then verified:
  - zero vivado/xsim/xsimk/xvlog/xelab processes on host;
  - zero w1_gate_and_M_pipeline.py python processes;
  - main repo tracked modified files still the pre-existing 58, none touched after 19:00.

What these files are (PARTIAL / NOT EVIDENCE):
  - status_at_kill.json: status snapshot at kill time; phase=pregate_rfcseq_orig, step rfcseq_orig has NO rc/wall_s (never completed).
  - rfcseq_orig_PARTIAL.console.log: partial stdout/stderr of first ~50s of the UNMODIFIED ORIG (30d72065) official run_rfcseq_gate.bat inside isolated clone D:/p11_isolated/w1_gate_orig_20261220_231509. Incomplete run -> NO verdict, DO NOT cite as pass/fail.
  - pipeline_driver.log: driver stdout showing clone creation of orig & w1 dirs and STEP_BEGIN rfcseq_orig only.

What NEVER ran: W1 clone gates, 41-gate matrix, any Vivado build (M build dir never created), any board programming, QSPI writes, git commits/pushes.
Isolated clones left on disk outside main repo for audit only: D:/p11_isolated/w1_gate_orig_20261220_231509, D:/p11_isolated/w1_gate_w1_20261220_231509.
