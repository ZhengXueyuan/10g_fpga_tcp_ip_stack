# -*- coding: utf-8 -*-
"""Generate build_incr_stage2.py from build_arm_stage2.py (adds env-gated incremental tcl patch)."""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
src = os.path.join(HERE, "build_arm_stage2.py")
dst = os.path.join(HERE, "build_incr_stage2.py")
t = open(src, encoding="utf-8").read()

anchor = '    rc, out = run_capture(["git", "-C", bdir, "diff", "--name-only"])'
assert t.count(anchor) == 1

tcl_patch_code = '''    # --- incremental implementation tcl patch (env-gated P11_INCR_DCP block) ---
    tclp = os.path.join(bdir, "board", "build_p7b_ku5p.tcl")
    tb_raw = open(tclp, "rb").read()
    nlb = b"\\r\\n" if b"\\r\\n" in tb_raw[:4000] else b"\\n"
    a1 = b"reset_run impl_1" + nlb + b"catch {launch_runs impl_1 -to_step write_bitstream -jobs 8} e2"
    assert tb_raw.count(a1) == 1, "incr tcl anchor1 count=%d" % tb_raw.count(a1)
    incr_lines = [
        "# ---- P11 INCR (env-gated): project-mode incremental impl from an archived routed DCP ----",
        'set P11_INCR_DCP ""',
        'if {[info exists ::env(P11_INCR_DCP)] && $::env(P11_INCR_DCP) ne ""} {',
        '    set P11_INCR_DCP [file normalize $::env(P11_INCR_DCP)]',
        "}",
        'if {$P11_INCR_DCP ne ""} {',
        "    if {![file exists $P11_INCR_DCP]} {",
        '        puts "P11_INCR_DCP_MISSING = $P11_INCR_DCP"',
        '        puts "P7B_VERDICT = INCR_DCP_MISSING"',
        "        exit 1",
        "    }",
        '    set P11_INCR_DIRECTIVE "RuntimeOptimized"',
        '    if {[info exists ::env(P11_INCR_DIRECTIVE)] && $::env(P11_INCR_DIRECTIVE) ne ""} {',
        "        set P11_INCR_DIRECTIVE $::env(P11_INCR_DIRECTIVE)",
        "    }",
        "    set_property AUTO_INCREMENTAL_CHECKPOINT 0 [get_runs impl_1]",
        "    set_property INCREMENTAL_CHECKPOINT.DIRECTIVE $P11_INCR_DIRECTIVE [get_runs impl_1]",
        "    set_property INCREMENTAL_CHECKPOINT $P11_INCR_DCP [get_runs impl_1]",
        '    puts "P11_INCR_DCP = $P11_INCR_DCP"',
        '    puts "P11_INCR_DIRECTIVE = $P11_INCR_DIRECTIVE"',
        '    puts "P11_INCR_PROP = [get_property INCREMENTAL_CHECKPOINT [get_runs impl_1]]"',
        "} else {",
        '    puts "P11_INCR_DCP = <none>"',
        "}",
    ]
    blk = nlb.join(l.encode("ascii") for l in incr_lines) + nlb
    a1_new = b"reset_run impl_1" + nlb + blk + b"catch {launch_runs impl_1 -to_step write_bitstream -jobs 8} e2"
    tb_raw = tb_raw.replace(a1, a1_new, 1)
    a2 = b'catch {puts "P7B_IMPL_STATUS = [get_property STATUS [get_runs impl_1]]"}' + nlb
    assert tb_raw.count(a2) == 1, "incr tcl anchor2 count=%d" % tb_raw.count(a2)
    incr_ev = [
        'if {[info exists ::env(P11_INCR_DCP)] && $::env(P11_INCR_DCP) ne ""} {',
        '    set impl_log2 "${root_dir}/vivado_prj/${project_name}.runs/impl_1/runme.log"',
        "    set incr_used 0",
        "    if {[file exists $impl_log2]} {",
        "        set fh2 [open $impl_log2 r]",
        "        set itxt2 [read $fh2]",
        "        close $fh2",
        '        if {[string first "Incremental Compile tool flow is being used" $itxt2] >= 0} { set incr_used 1 }',
        "    }",
        '    puts "P11_INCR_ACTIVE = $incr_used"',
        "    foreach r {pre_placed placed routed} {",
        '        set rf "${root_dir}/vivado_prj/${project_name}.runs/impl_1/${top_module}_incremental_reuse_${r}.rpt"',
        '        puts "P11_INCR_RPT_${r}_EXISTS = [file exists $rf]"',
        "    }",
        "}",
    ]
    blk2 = nlb.join(l.encode("ascii") for l in incr_ev) + nlb
    tb_raw = tb_raw.replace(a2, a2 + blk2, 1)
    open(tclp, "wb").write(tb_raw)

'''
t = t.replace(anchor, tcl_patch_code + anchor, 1)

old_assert = '    assert changed_files == ["board/wrapper_p4.v", "rtl/tcp_rx.v"], "unexpected M diff files: %s" % changed_files'
new_assert = '    assert changed_files == ["board/build_p7b_ku5p.tcl", "board/wrapper_p4.v", "rtl/tcp_rx.v"], "unexpected M diff files: %s" % changed_files'
assert t.count(old_assert) == 1
t = t.replace(old_assert, new_assert, 1)

old_key = '    key_lines = []\n    for l in stdout_txt.splitlines():'
new_key = '    incr_lines_out = [l.strip() for l in stdout_txt.splitlines() if l.startswith("P11_INCR")]\n    key_lines = []\n    for l in stdout_txt.splitlines():'
assert t.count(old_key) == 1
t = t.replace(old_key, new_key, 1)

old_upd = '        "env_from_bat": env_from_bat, "vivado_maxThreads": max_threads,'
new_upd = '        "env_from_bat": env_from_bat, "vivado_maxThreads": max_threads,\n        "P11_INCR_lines": incr_lines_out,'
assert t.count(old_upd) == 1
t = t.replace(old_upd, new_upd, 1)

old_arc = '    shutil.copy2(bat_console, os.path.join(arc_big, "M_bat_console.log"))'
new_arc = ('    shutil.copy2(bat_console, os.path.join(arc_big, "M_bat_console.log"))\n'
           '    for fn in sorted(os.listdir(impl)) if os.path.isdir(impl) else []:\n'
           '        if fn.startswith("wrapper_p4_incremental_reuse"):\n'
           '            sp = os.path.join(impl, fn)\n'
           '            if os.path.isfile(sp):\n'
           '                shutil.copy2(sp, os.path.join(arc_big, fn))\n'
           '                shutil.copy2(sp, os.path.join(RAW, fn))')
assert t.count(old_arc) == 1
t = t.replace(old_arc, new_arc, 1)

# copy the arm env bat VERBATIM (it already carries its own BID + ref DCP path; a 0x63->bid
# text replacement would corrupt ref_0x63_routed.dcp)
old_bt = '        bt = bt.replace(b"0x66", ARM_BID.encode("ascii")).replace(b"0x63", ARM_BID.encode("ascii"))'
new_bt = '        bt = bt  # verbatim copy (arm bat already carries its BID / ref DCP path)'
assert t.count(old_bt) == 1
t = t.replace(old_bt, new_bt, 1)

open(dst, "w", encoding="utf-8", newline="\n").write(t)
print("written", dst, len(t))
