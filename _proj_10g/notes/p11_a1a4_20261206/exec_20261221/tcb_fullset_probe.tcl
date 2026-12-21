#=============================================================================
# tcb_fullset_probe.tcl -- READ-ONLY Vivado DCP probe:
#   FULL-SET TCB write-port timing query
#   (KIMI plan 2026-12-20 sec 8.8 B.2 + sec 7.2 item 3 + sec 3.5).
#
# Why:
#   The 13 hard-coded `from`-family patterns in board/build_p7b_ku5p.tcl
#   (P11_STA_TCB_GATE) enumerated sources instead of TCB write targets and
#   missed G1 (u_tcp_tx/u_fifo_b/rptr -> u_tcb/rcv_wnd).  On 0x63 the family
#   gate reported P11_STA_TCB_MIN = 0.048 while the real global WNS was
#   0.046 (host = u_tcp_tx/u_fifo_b/rptr_reg[4]/C ->
#   u_tcb/rcv_wnd_r_reg[14][15]/CE).  This probe queries the FULL SET of
#   TCB write-target pins so no source pattern can hide the worst path:
#     - stacks: u_tcb and u_tcb2 (c4 / P11_DUAL profile instantiates both)
#     - 7 field arrays of rtl/tcb.v (N=16 slots each):
#         rcv_nxt_r[31:0], snd_nxt_r[31:0], snd_una_r[31:0],
#         rcv_wnd_r[15:0], snd_wnd_r[15:0], state_r[3:0], wscale_r[3:0]
#       => 16 * (32+32+32+16+16+4+4) = 2176 FFs per stack, 4352 total.
#     - for BOTH pin types: /CE (clock enable) and /D (data input)
#
#   Queries per set:
#     setup_min  : get_timing_paths -to $pins -delay_type max -max_paths 1
#     setup_fail : get_timing_paths -to $pins -delay_type max
#                    -slack_lesser_than 0.0 -max_paths 50000   -> llength
#     hold_min   : get_timing_paths -to $pins -delay_type min -max_paths 1
#     hold_fail  : get_timing_paths -to $pins -delay_type min
#                    -slack_lesser_than 0.0 -max_paths 50000   -> llength
#   NOTE: get_timing_paths default -nworst = 1 path per endpoint, so the
#   returned path count == number of failing endpoints.
#
#   Cross-check (KIMI sec 7.2 item 3):
#     COVERAGE_GAP_SUSPECT = 1 if full-set TCB CE (and/or D via
#     TCB_FULLSET_TCB_MIN) setup min slack > global worst setup slack + 0.001
#     (the 0x63 0.046-vs-0.048 blind-spot sign).  Global worst setup slack is
#     read from get_timing_paths -delay_type max -max_paths 1; the DP clock
#     group g_hw.clk_out0 WNS is printed too and a secondary
#     COVERAGE_GAP_SUSPECT_DP line is emitted.
#
# Read-only:
#   open_checkpoint only.  No files written; no report_timing -file; no
#   bitstream; no QSPI; no hardware server.  Run with cwd outside the repo.
#
# Vivado 2025.2 / Tcl 8.6 batch-mode quirks respected:
#   - NO foreach-in-collection iteration command anywhere (the API is absent
#     in this mode; the script only uses llength / lindex / get_property on
#     the returned collections, which yield Tcl lists, plus plain foreach
#     over lists produced by get_property NAME).
#   - get_property SLACK/STARTPOINT_PIN/ENDPOINT_PIN/LOGIC_LEVELS on
#     [lindex $paths 0] (same property names as board/p11_sta_tcb_probe.tcl
#     and A13_FIX_WINID_20261219/dcp_probe/*.tcl).
#   - all stdout lines are ASCII key=value so a parser never trips on locale.
#
# Usage:
#   P11_STA_DCP=<routed.dcp> vivado -mode batch \
#       -source tcb_fullset_probe.tcl -nojournal -nolog
#   (a positional tclarg / argv[0] also works and overrides the env var)
#   Normal entry point: python run_tcb_probe.py --dcp <path> --out <outdir>
#
# Exit codes:
#   0 = probe completed and every query had data (TCB_FULLSET_NA_FLAG = 0)
#   2 = input error: DCP env/arg missing or DCP file not found
#   3 = probe completed but >=1 query returned empty / NA / truncated
#       (TCB_FULLSET_NA_FLAG = 1; see TCB_FULLSET_NA / *_NA / *_WORST lines)
#   1 = fatal script error (open_checkpoint failed / unexpected Tcl error)
#
# Output anchors (machine-parseable; see header comments per line):
#   TCB_FULLSET_PROBE = START
#   TCB_FULLSET_DCP = <path>
#   TCB_FULLSET_INSTANCE <stack> present=<0|1>
#   TCB_FULLSET_CENSUS <stack> status=ok <cellbase>=<n> ...
#   TCB_FULLSET_EXPECTED stack_base=2176 total_base=4352 ...
#   TCB_FULLSET <stack> <CE|D> n_pins=<n> setup_min=<v|NA> \
#       setup_fail_endpoints=<n|NA> hold_min=<v|NA> \
#       hold_fail_endpoints=<n|NA> setup_truncated=<0|1> \
#       hold_truncated=<0|1> expected_base=<n> delta_pins=<n> na=<0|1>
#   TCB_FULLSET_NA <stack> <CE|D> n_pins=<n> reason=<token>
#   TCB_FULLSET_WORST <stack> <CE|D> SETUP slack=<v> src=.. dst=.. lvl=..
#   TCB_FULLSET_WORST <stack> <CE|D> HOLD  slack=<v> src=.. dst=.. lvl=..
#   TCB_FULLSET_TOP <stack> <CE|D> SETUP rank=<k> slack=<v> src=.. dst=.. lvl=..
#   TCB_FULLSET_FIELD <stack> <field> <CE|D> n_pins=<n> setup_min=.. \
#       setup_fail_endpoints=.. hold_min=.. hold_fail_endpoints=.. \
#       setup_truncated=.. hold_truncated=.. expected_base=.. \
#       delta_pins=.. na=..
#   TCB_FULLSET_FIELD_NA <stack> <field> <CE|D> n_pins=<n> reason=<token>
#   TCB_FULLSET_FIELD_WORST <stack> <field> <CE|D> SETUP slack=.. src=.. dst=.. lvl=..
#   TCB_FULLSET_TOTAL ALL <CE|D|ALL> n_pins=.. setup_min=.. \
#       setup_fail_endpoints=.. hold_min=.. hold_fail_endpoints=.. ...
#   TCB_FULLSET_TOTAL_WORST ALL <CE|D|ALL> SETUP|HOLD slack=.. src=.. dst=.. lvl=..
#   TCB_FULLSET_TCB_CE_MIN = <v|NA>
#   TCB_FULLSET_TCB_D_MIN  = <v|NA>
#   TCB_FULLSET_TCB_MIN    = <v|NA>
#   TCB_FULLSET_GLOBAL_WNS = <v|NA> src=.. dst=.. lvl=..
#   TCB_FULLSET_GLOBAL_HOLD_MIN = <v|NA>
#   TCB_FULLSET_DP_GROUP_WNS = <v|NA> src=.. dst=.. lvl=..
#   TCB_FULLSET_COVERAGE tcb_ce_min=.. tcb_d_min=.. global_wns=.. \
#       diff_ce_minus_global=.. tol=0.001 suspect=.. global_worst_is_tcb=.. ...
#   COVERAGE_GAP_SUSPECT = <0|1|NA> tcb_ce_min=.. global_wns=.. diff=.. tol=0.001 ...
#   COVERAGE_GAP_SUSPECT_DP = <0|1|NA> ...
#   TCB_FULLSET_NA_FLAG = <0|1>
#   TCB_FULLSET_VERDICT = COMPLETE|NA|ERROR
#   TCB_FULLSET_DONE = 1
#=============================================================================

proc tcb_oneline {s} {
    set t [string map [list "\n" " " "\r" " " "\t" " "] $s]
    return $t
}

proc tcb_sanitize {s} {
    set t [string map [list "\n" " " "\r" " " "\t" " "] $s]
    regsub -all {\s+} $t "_" t
    regsub -all {[^A-Za-z0-9_.:/=-]} $t "_" t
    if {[string length $t] > 240} {
        set t [string range $t 0 239]
    }
    return $t
}

proc tcb_fmt {v} {
    if {$v eq ""} { return "NA" }
    if {![string is double -strict $v]} { return "NA" }
    return [format "%.6f" [expr {double($v)}]]
}

# Extract {ok slack src dst lvl err} from a get_timing_paths result.
proc tcb_path_props {plist} {
    if {[llength $plist] == 0} {
        return [list 0 "" "" "" "" "no_timing_path"]
    }
    set path [lindex $plist 0]
    if {[catch {
        set sl [string trim [get_property SLACK $path]]
        set sp [string trim [get_property STARTPOINT_PIN $path]]
        set ep [string trim [get_property ENDPOINT_PIN $path]]
        set lv [string trim [get_property LOGIC_LEVELS $path]]
    } err]} {
        return [list 0 "" "" "" "" "property_error:[tcb_sanitize $err]"]
    }
    if {$sl eq "" || ![string is double -strict $sl]} {
        return [list 0 "" "" "" "" "bad_slack:[tcb_sanitize $sl]"]
    }
    return [list 1 $sl $sp $ep $lv ""]
}

# Worst (single) timing path to a pin set. Returns {ok slack src dst lvl err}.
proc tcb_q_worst {pins delay_type} {
    if {[catch {set plist [get_timing_paths -to $pins -delay_type $delay_type -max_paths 1]} err]} {
        return [list 0 "" "" "" "" "query_error:[tcb_sanitize $err]"]
    }
    return [tcb_path_props $plist]
}

# Failing-endpoint count to a pin set. Returns {ok count truncated err}.
proc tcb_q_fail {pins delay_type maxfail} {
    if {[catch {set flist [get_timing_paths -to $pins -delay_type $delay_type -slack_lesser_than 0.0 -max_paths $maxfail]} err]} {
        return [list 0 "" 0 "query_error:[tcb_sanitize $err]"]
    }
    set n [llength $flist]
    set trunc 0
    if {$n >= $maxfail} { set trunc 1 }
    return [list 1 $n $trunc ""]
}

# Top-N worst paths to a pin set. Returns a list of {ok slack src dst lvl err}.
proc tcb_q_top {pins delay_type topn} {
    set out {}
    if {[catch {set plist [get_timing_paths -to $pins -delay_type $delay_type -max_paths $topn -sort_by slack]} err]} {
        lappend out [list 0 "" "" "" "" "query_error:[tcb_sanitize $err]"]
        return $out
    }
    set np [llength $plist]
    for {set k 0} {$k < $np} {incr k} {
        set path [lindex $plist $k]
        if {[catch {
            set sl [string trim [get_property SLACK $path]]
            set sp [string trim [get_property STARTPOINT_PIN $path]]
            set ep [string trim [get_property ENDPOINT_PIN $path]]
            set lv [string trim [get_property LOGIC_LEVELS $path]]
        } err]} {
            lappend out [list 0 "" "" "" "" "property_error:[tcb_sanitize $err]"]
            continue
        }
        if {$sl eq "" || ![string is double -strict $sl]} {
            lappend out [list 0 "" "" "" "" "bad_slack:[tcb_sanitize $sl]"]
            continue
        }
        lappend out [list 1 $sl $sp $ep $lv ""]
    }
    return $out
}

# NA result tuple (15 fields, see tcb_do_query).
proc tcb_na_result {reason} {
    return [list 0 "NA" "NA" 0 "NA" "NA" 0 1 $reason "" "" "" "" "" "" ""]
}

# Run all four queries for a pin set.
# Returns 15-field list:
#  0 n_pins
#  1 setup_min  (raw numeric or "NA")
#  2 setup_fail_endpoints (int or "NA")
#  3 setup_truncated (0/1)
#  4 hold_min   (raw numeric or "NA")
#  5 hold_fail_endpoints (int or "NA")
#  6 hold_truncated (0/1)
#  7 na flag (0/1; 1 if any query empty / error / truncated / below expected)
#  8 reason token string (sanitized, ';'-separated; "" if na=0)
#  9 setup worst src   10 setup worst dst   11 setup worst lvl
# 12 hold worst src    13 hold worst dst    14 hold worst lvl
proc tcb_do_query {pins expected_base maxfail} {
    set n [llength $pins]
    if {$n == 0} {
        return [tcb_na_result "no_pins"]
    }
    set na 0
    set reasons {}
    if {$n < $expected_base} {
        set na 1
        lappend reasons "pin_count_below_expected:${n}_lt_${expected_base}"
    }

    lassign [tcb_q_worst $pins max] s_ok s_sl s_sp s_ep s_lv s_err
    if {!$s_ok} {
        set s_sl "NA"; set s_sp ""; set s_ep ""; set s_lv ""
        set na 1
        lappend reasons "setup_worst:$s_err"
    }
    lassign [tcb_q_fail $pins max $maxfail] sf_ok s_fn s_ft s_ferr
    if {!$sf_ok} {
        set s_fn "NA"; set s_ft 0
        set na 1
        lappend reasons "setup_fail:$s_ferr"
    } elseif {$s_ft} {
        set na 1
        lappend reasons "setup_fail_truncated_at_$maxfail"
    }

    lassign [tcb_q_worst $pins min] h_ok h_sl h_sp h_ep h_lv h_err
    if {!$h_ok} {
        set h_sl "NA"; set h_sp ""; set h_ep ""; set h_lv ""
        set na 1
        lappend reasons "hold_worst:$h_err"
    }
    lassign [tcb_q_fail $pins min $maxfail] hf_ok h_fn h_ft h_ferr
    if {!$hf_ok} {
        set h_fn "NA"; set h_ft 0
        set na 1
        lappend reasons "hold_fail:$h_ferr"
    } elseif {$h_ft} {
        set na 1
        lappend reasons "hold_fail_truncated_at_$maxfail"
    }

    set reason ""
    if {[llength $reasons] > 0} {
        set reason [join $reasons ";"]
    }
    return [list $n $s_sl $s_fn $s_ft $h_sl $h_fn $h_ft $na $reason \
                 $s_sp $s_ep $s_lv $h_sp $h_ep $h_lv]
}

proc tcb_report_set {stack pin pat expected_base maxfail topn} {
    set pins_ok 1
    set pins ""
    if {[catch {set pins [get_pins -hier -quiet -regexp $pat]} perr]} {
        set pins_ok 0
        set r [tcb_na_result "pin_query_error:[tcb_sanitize $perr]"]
    } else {
        set r [tcb_do_query $pins $expected_base $maxfail]
    }
    lassign $r n s_sl s_fn s_ft h_sl h_fn h_ft na reason s_sp s_ep s_lv h_sp h_ep h_lv
    puts [format "TCB_FULLSET %s %s n_pins=%d setup_min=%s setup_fail_endpoints=%s hold_min=%s hold_fail_endpoints=%s setup_truncated=%s hold_truncated=%s expected_base=%d delta_pins=%d na=%d" \
        $stack $pin $n [tcb_fmt $s_sl] $s_fn [tcb_fmt $h_sl] $h_fn $s_ft $h_ft $expected_base [expr {$n - $expected_base}] $na]
    if {$na} {
        set rtxt $reason
        if {$rtxt eq ""} { set rtxt "na" }
        puts [format "TCB_FULLSET_NA %s %s n_pins=%d reason=%s" $stack $pin $n $rtxt]
    }
    if {$pins_ok && $n > 0} {
        if {[string is double -strict $s_sl]} {
            puts "TCB_FULLSET_WORST $stack $pin SETUP slack=[tcb_fmt $s_sl] src=$s_sp dst=$s_ep lvl=$s_lv"
        }
        if {[string is double -strict $h_sl]} {
            puts "TCB_FULLSET_WORST $stack $pin HOLD slack=[tcb_fmt $h_sl] src=$h_sp dst=$h_ep lvl=$h_lv"
        }
        set tops [tcb_q_top $pins max $topn]
        set rank 0
        foreach t $tops {
            incr rank
            lassign $t tok tsl tsp tep tlv terr
            if {$tok} {
                puts "TCB_FULLSET_TOP $stack $pin SETUP rank=$rank slack=[tcb_fmt $tsl] src=$tsp dst=$tep lvl=$tlv"
            } else {
                puts "TCB_FULLSET_TOP $stack $pin SETUP rank=$rank slack=NA err=$terr"
            }
        }
    }
    return $r
}

proc tcb_report_field {stack field pin pat expected_base maxfail} {
    set pins_ok 1
    set pins ""
    if {[catch {set pins [get_pins -hier -quiet -regexp $pat]} perr]} {
        set pins_ok 0
        set r [tcb_na_result "pin_query_error:[tcb_sanitize $perr]"]
    } else {
        set r [tcb_do_query $pins $expected_base $maxfail]
    }
    lassign $r n s_sl s_fn s_ft h_sl h_fn h_ft na reason s_sp s_ep s_lv h_sp h_ep h_lv
    puts [format "TCB_FULLSET_FIELD %s %s %s n_pins=%d setup_min=%s setup_fail_endpoints=%s hold_min=%s hold_fail_endpoints=%s setup_truncated=%s hold_truncated=%s expected_base=%d delta_pins=%d na=%d" \
        $stack $field $pin $n [tcb_fmt $s_sl] $s_fn [tcb_fmt $h_sl] $h_fn $s_ft $h_ft $expected_base [expr {$n - $expected_base}] $na]
    if {$na} {
        set rtxt $reason
        if {$rtxt eq ""} { set rtxt "na" }
        puts [format "TCB_FULLSET_FIELD_NA %s %s %s n_pins=%d reason=%s" $stack $field $pin $n $rtxt]
    }
    if {$pins_ok && $n > 0 && [string is double -strict $s_sl]} {
        puts "TCB_FULLSET_FIELD_WORST $stack $field $pin SETUP slack=[tcb_fmt $s_sl] src=$s_sp dst=$s_ep lvl=$s_lv"
    }
    return $r
}

proc tcb_report_total {pinlabel pat expected_base maxfail} {
    set pins_ok 1
    set pins ""
    if {[catch {set pins [get_pins -hier -quiet -regexp $pat]} perr]} {
        set pins_ok 0
        set r [tcb_na_result "pin_query_error:[tcb_sanitize $perr]"]
    } else {
        set r [tcb_do_query $pins $expected_base $maxfail]
    }
    lassign $r n s_sl s_fn s_ft h_sl h_fn h_ft na reason s_sp s_ep s_lv h_sp h_ep h_lv
    puts [format "TCB_FULLSET_TOTAL ALL %s n_pins=%d setup_min=%s setup_fail_endpoints=%s hold_min=%s hold_fail_endpoints=%s setup_truncated=%s hold_truncated=%s expected_base=%d delta_pins=%d na=%d" \
        $pinlabel $n [tcb_fmt $s_sl] $s_fn [tcb_fmt $h_sl] $h_fn $s_ft $h_ft $expected_base [expr {$n - $expected_base}] $na]
    if {$na} {
        set rtxt $reason
        if {$rtxt eq ""} { set rtxt "na" }
        puts [format "TCB_FULLSET_TOTAL_NA ALL %s n_pins=%d reason=%s" $pinlabel $n $rtxt]
    }
    if {$pins_ok && $n > 0} {
        if {[string is double -strict $s_sl]} {
            puts "TCB_FULLSET_TOTAL_WORST ALL $pinlabel SETUP slack=[tcb_fmt $s_sl] src=$s_sp dst=$s_ep lvl=$s_lv"
        }
        if {[string is double -strict $h_sl]} {
            puts "TCB_FULLSET_TOTAL_WORST ALL $pinlabel HOLD slack=[tcb_fmt $h_sl] src=$h_sp dst=$h_ep lvl=$h_lv"
        }
    }
    return $r
}

proc tcb_main {} {
    puts "TCB_FULLSET_PROBE = START"
    puts "TCB_FULLSET_TCL_PATCHLEVEL = [info patchlevel]"
    set fopc [info commands foreach_in_coll*]
    puts "TCB_FULLSET_FOREACH_IN_COLLECTION_COUNT = [llength $fopc]"

    # ---- resolve DCP path (env P11_STA_DCP primary; argv[0] overrides) ----
    set dcp ""
    if {[info exists ::env(P11_STA_DCP)] && [string trim $::env(P11_STA_DCP)] ne ""} {
        set dcp [string trim $::env(P11_STA_DCP)]
    }
    if {[info exists argv] && [llength $argv] > 0} {
        set a [string trim [lindex $argv 0]]
        if {$a ne ""} {
            if {$dcp ne "" && $a ne $dcp} {
                puts "TCB_FULLSET_NOTE argv_overrides_env = 1"
            }
            set dcp $a
        }
    }
    if {$dcp eq ""} {
        puts "TCB_FULLSET_DCP_MISSING"
        puts "TCB_FULLSET_ERROR = P11_STA_DCP env not set and no positional arg"
        puts "TCB_FULLSET_VERDICT = ERROR"
        return 2
    }
    if {![file exists $dcp]} {
        puts "TCB_FULLSET_DCP_MISSING"
        puts "TCB_FULLSET_ERROR = DCP_NOT_FOUND path=$dcp"
        puts "TCB_FULLSET_VERDICT = ERROR"
        return 2
    }
    puts "TCB_FULLSET_DCP = $dcp"
    if {[catch {open_checkpoint $dcp} err]} {
        puts "TCB_FULLSET_ERROR = open_checkpoint_failed:[tcb_oneline $err]"
        puts "TCB_FULLSET_VERDICT = ERROR"
        return 1
    }
    puts "TCB_FULLSET_OPEN_CHECKPOINT = OK"

    # ---- profile geometry (rtl/tcb.v N=16 slots x 7 field arrays) ----
    set stacks {u_tcb u_tcb2}
    set fields {rcv_nxt 32 snd_nxt 32 snd_una 32 rcv_wnd 16 snd_wnd 16 state 4 wscale 4}
    set field_re "rcv_nxt_r|snd_nxt_r|snd_una_r|rcv_wnd_r|snd_wnd_r|state_r|wscale_r"
    set slots 16
    set maxfail 50000
    set tol 0.001
    set stack_expected 0
    foreach {fname width} $fields {
        incr stack_expected [expr {$slots * $width}]
    }
    set total_expected [expr {2 * $stack_expected}]
    puts "TCB_FULLSET_EXPECTED stack_base=$stack_expected total_base=$total_expected basis=2stacks_16slots_7fields"

    # ---- instance presence ----
    foreach stack $stacks {
        set present 0
        if {![catch {set ic [get_cells -hier -quiet -regexp [format {^%s$} $stack]]} cerr]} {
            if {[llength $ic] > 0} { set present 1 }
        }
        if {!$present} {
            if {![catch {set ic2 [get_cells -hier -quiet -regexp [format {^%s/} $stack]]} cerr2]} {
                if {[llength $ic2] > 0} { set present 1 }
            }
        }
        puts [format "TCB_FULLSET_INSTANCE %s present=%d" $stack $present]
    }

    # ---- sequential-cell census under each TCB instance (naming diagnostic) ----
    foreach stack $stacks {
        set cstat "ok"
        set ctxt ""
        if {[catch {
            set cpins [get_pins -hier -quiet -regexp [format {^%s/[^/]*_reg.*/(CE|D)$} $stack]]
            if {[llength $cpins] == 0} {
                set ctxt "NONE"
            } else {
                set pnames [get_property NAME $cpins]
                set cellnames {}
                foreach pn $pnames {
                    set cn $pn
                    regsub {/(CE|D)$} $cn {} cn
                    lappend cellnames $cn
                }
                set cellnames [lsort -unique $cellnames]
                catch {array unset cbase}
                array set cbase {}
                foreach cn $cellnames {
                    set b $cn
                    regsub -all {\[[0-9]+\]} $b {} b
                    regsub {_rep.*$} $b {} b
                    if {[info exists cbase($b)]} {
                        incr cbase($b)
                    } else {
                        set cbase($b) 1
                    }
                }
                set cparts {}
                foreach b [lsort [array names cbase]] {
                    set cv $cbase($b)
                    lappend cparts "${b}=${cv}"
                }
                set ctxt [join $cparts " "]
            }
        } cerr]} {
            set cstat "unavailable"
            set ctxt "err=[tcb_sanitize $cerr]"
        }
        puts [format "TCB_FULLSET_CENSUS %s status=%s %s" $stack $cstat $ctxt]
    }

    set na_flag 0

    # ---- aggregate per (stack, pin type) ----
    foreach stack $stacks {
        foreach pin {CE D} {
            set pat [format {^%s/(%s)_reg[^/]*/%s$} $stack $field_re $pin]
            set r [tcb_report_set $stack $pin $pat $stack_expected $maxfail 5]
            if {[lindex $r 7] == 1} { set na_flag 1 }
        }
    }

    # ---- per-field breakdown (stack x field x pin type) ----
    foreach stack $stacks {
        foreach {fname width} $fields {
            set fexp [expr {$slots * $width}]
            foreach pin {CE D} {
                set pat [format {^%s/%s_r_reg[^/]*/%s$} $stack $fname $pin]
                set r [tcb_report_field $stack $fname $pin $pat $fexp $maxfail]
                if {[lindex $r 7] == 1} { set na_flag 1 }
            }
        }
    }

    # ---- aggregated totals (direct queries over both stacks) ----
    set ce_r [list]
    set d_r [list]
    foreach pin {CE D} {
        set pat [format {^u_tcb2?/(%s)_reg[^/]*/%s$} $field_re $pin]
        set r [tcb_report_total $pin $pat $total_expected $maxfail]
        if {[lindex $r 7] == 1} { set na_flag 1 }
        if {$pin eq "CE"} { set ce_r $r } else { set d_r $r }
    }
    set pat_all [format {^u_tcb2?/(%s)_reg[^/]*/(CE|D)$} $field_re]
    set all_r [tcb_report_total "ALL" $pat_all [expr {2 * $total_expected}] $maxfail]
    if {[lindex $all_r 7] == 1} { set na_flag 1 }

    set ce_min [lindex $ce_r 1]
    set d_min [lindex $d_r 1]
    puts "TCB_FULLSET_TCB_CE_MIN = [tcb_fmt $ce_min]"
    puts "TCB_FULLSET_TCB_D_MIN = [tcb_fmt $d_min]"
    set tcb_min "NA"
    if {[string is double -strict $ce_min] && [string is double -strict $d_min]} {
        if {[expr {double($ce_min) <= double($d_min)}]} {
            set tcb_min $ce_min
        } else {
            set tcb_min $d_min
        }
    } elseif {[string is double -strict $ce_min]} {
        set tcb_min $ce_min
    } elseif {[string is double -strict $d_min]} {
        set tcb_min $d_min
    }
    puts "TCB_FULLSET_TCB_MIN = [tcb_fmt $tcb_min]"

    # ---- global WNS / hold / DP group WNS ----
    set g_sl "NA"; set g_sp ""; set g_ep ""; set g_lv ""
    if {[catch {set gpl [get_timing_paths -delay_type max -max_paths 1]} gerr]} {
        puts "TCB_FULLSET_GLOBAL_WNS_ERROR = [tcb_oneline $gerr]"
    } else {
        lassign [tcb_path_props $gpl] g_ok g_sl g_sp g_ep g_lv g_err
        if {!$g_ok} {
            set g_sl "NA"
            puts "TCB_FULLSET_GLOBAL_WNS_ERROR = $g_err"
        }
    }
    puts "TCB_FULLSET_GLOBAL_WNS = [tcb_fmt $g_sl] src=$g_sp dst=$g_ep lvl=$g_lv"

    set gh_sl "NA"
    if {![catch {set ghpl [get_timing_paths -delay_type min -max_paths 1]} gherr]} {
        lassign [tcb_path_props $ghpl] gh_ok gh_sl gh_sp gh_ep gh_lv gh_err
        if {!$gh_ok} { set gh_sl "NA" }
    }
    puts "TCB_FULLSET_GLOBAL_HOLD_MIN = [tcb_fmt $gh_sl]"

    set dp_sl "NA"; set dp_sp ""; set dp_ep ""; set dp_lv ""
    if {[catch {set dppl [get_timing_paths -group g_hw.clk_out0 -delay_type max -max_paths 1]} dperr]} {
        puts "TCB_FULLSET_DP_GROUP_WNS_ERROR = [tcb_oneline $dperr]"
    } else {
        lassign [tcb_path_props $dppl] dp_ok dp_sl dp_sp dp_ep dp_lv dp_err
        if {!$dp_ok} {
            set dp_sl "NA"
            puts "TCB_FULLSET_DP_GROUP_WNS_ERROR = $dp_err"
        }
    }
    puts "TCB_FULLSET_DP_GROUP_WNS = [tcb_fmt $dp_sl] src=$dp_sp dst=$dp_ep lvl=$dp_lv"

    # ---- COVERAGE_GAP_SUSPECT cross-check ----
    set tcb_pin_re {^u_tcb2?/(rcv_nxt_r|snd_nxt_r|snd_una_r|rcv_wnd_r|snd_wnd_r|state_r|wscale_r)_reg[^/]*/(CE|D)$}
    set g_is_tcb 0
    if {[regexp -- $tcb_pin_re $g_ep]} { set g_is_tcb 1 }
    set dp_is_tcb 0
    if {[regexp -- $tcb_pin_re $dp_ep]} { set dp_is_tcb 1 }
    if {[string is double -strict $ce_min] && [string is double -strict $g_sl]} {
        set diff [expr {double($ce_min) - double($g_sl)}]
        set susp 0
        if {$diff > $tol} { set susp 1 }
        puts [format "TCB_FULLSET_COVERAGE tcb_ce_min=%s tcb_d_min=%s global_wns=%s diff_ce_minus_global=%.6f tol=%.3f suspect=%d global_worst_is_tcb=%d global_wns_src=%s global_wns_dst=%s global_wns_lvl=%s dp_group_wns=%s dp_worst_is_tcb=%d" \
            [tcb_fmt $ce_min] [tcb_fmt $d_min] [tcb_fmt $g_sl] $diff $tol $susp $g_is_tcb $g_sp $g_ep $g_lv [tcb_fmt $dp_sl] $dp_is_tcb]
        puts [format "COVERAGE_GAP_SUSPECT = %d tcb_ce_min=%s global_wns=%s diff=%.6f tol=%.3f global_wns_src=%s global_wns_dst=%s global_wns_lvl=%s global_worst_is_tcb=%d" \
            $susp [tcb_fmt $ce_min] [tcb_fmt $g_sl] $diff $tol $g_sp $g_ep $g_lv $g_is_tcb]
        if {[string is double -strict $dp_sl]} {
            set ddiff [expr {double($ce_min) - double($dp_sl)}]
            set susp_dp 0
            if {$ddiff > $tol} { set susp_dp 1 }
            puts [format "COVERAGE_GAP_SUSPECT_DP = %d tcb_ce_min=%s dp_group_wns=%s diff=%.6f tol=%.3f dp_worst_is_tcb=%d dp_wns_src=%s dp_wns_dst=%s" \
                $susp_dp [tcb_fmt $ce_min] [tcb_fmt $dp_sl] $ddiff $tol $dp_is_tcb $dp_sp $dp_ep]
        } else {
            puts "COVERAGE_GAP_SUSPECT_DP = NA (dp_group_wns unavailable)"
        }
    } else {
        puts "TCB_FULLSET_COVERAGE tcb_ce_min=[tcb_fmt $ce_min] tcb_d_min=[tcb_fmt $d_min] global_wns=[tcb_fmt $g_sl] suspect=NA"
        puts "COVERAGE_GAP_SUSPECT = NA (tcb_ce_min or global_wns unavailable)"
    }

    puts "TCB_FULLSET_NA_FLAG = $na_flag"
    catch {close_design}
    if {$na_flag} {
        puts "TCB_FULLSET_VERDICT = NA"
        puts "TCB_FULLSET_DONE = 1"
        return 3
    }
    puts "TCB_FULLSET_VERDICT = COMPLETE"
    puts "TCB_FULLSET_DONE = 1"
    return 0
}

set tcb_rc 0
if {[catch {set tcb_rc [tcb_main]} tcb_top_err]} {
    puts "TCB_FULLSET_ERROR = [tcb_oneline $tcb_top_err]"
    puts "TCB_FULLSET_VERDICT = ERROR"
    puts "TCB_FULLSET_DONE = 0"
    catch {close_design}
    exit 1
}
exit $tcb_rc
