#=============================================================================
# p11_build_cfg.tcl — P11 P3 (H-4/M-14): 构建配置 / HLS 网表配对 / 变体选择
#
#   纯 proc 文件 (不创建工程); 被 board/build_p7b_ku5p.tcl source, 也被
#   gates/tcl/run_p11_buildcfg_gate.tcl 单测 (正控 + 负控)。
#
#   规则 (设计件 §5.5 + FINDINGS H-4/M-14):
#     · 板构建必须 P11_CFG_ENFORCE=1, 且恰一个 P11_CFG_C{1,2,3,4}
#     · P11_DUAL=1  ⇒ HLS 网表必须有 i_tcp_adv_wnd 端口, 且宏 P11_HLS_ADV_WND=1
#     · P11_DUAL=0 ⇒ HLS 网表必须无该端口, 且不得定义该宏
#   失败返回 verdict 名; 调用方打印 `P7B_VERDICT = <verdict>` 并 exit 1。
#=============================================================================

# 返回 {ok verdict config dual advwnd}
proc p11_build_cfg_check {defs adv_hits} {
    set cn 0
    set cfg ""
    foreach {nm tag} {P11_CFG_C1 c1 P11_CFG_C2 c2 P11_CFG_C3 c3 P11_CFG_C4 c4} {
        if {[lsearch -exact $defs "${nm}=1"] >= 0} { incr cn; set cfg $tag }
    }
    set enf  [expr {[lsearch -exact $defs "P11_CFG_ENFORCE=1"] >= 0}]
    set dual [expr {[lsearch -exact $defs "P11_DUAL=1"] >= 0}]
    set advw [expr {[lsearch -exact $defs "P11_HLS_ADV_WND=1"] >= 0}]
    if {!$enf}                    { return [list 0 P11_CFG_ENFORCE_MISSING       $cfg $dual $advw] }
    if {$cn != 1}                 { return [list 0 P11_CFG_SELECT_ONE            $cfg $dual $advw] }
    if {$dual && $adv_hits <= 0}  { return [list 0 P11_HLS_PORT_MISSING           $cfg $dual $advw] }
    if {$dual && !$advw}          { return [list 0 P11_HLS_ADV_WND_MACRO_MISSING $cfg $dual $advw] }
    if {!$dual && $adv_hits > 0}  { return [list 0 P11_HLS_PORT_UNEXPECTED        $cfg $dual $advw] }
    if {!$dual && $advw}          { return [list 0 P11_HLS_ADV_WND_MACRO_UNEXPECTED $cfg $dual $advw] }
    return [list 1 OK $cfg $dual $advw]
}

# 变体 -> HLS 网表目录 (绝对路径); 未知变体返回空串
#   c1           = 0x2A 单 IP 归档 (MAX=3, 无 adv_wnd)
#   p2_dual_max3 = P2 双 IP 归档 (MAX=3, 无 adv_wnd)
#   p3_dual_max8 = P3 双 IP 归档 (MAX=8, 有 i_tcp_adv_wnd)
proc p11_hls_variant_dir {root variant} {
    switch -- $variant {
        c1 {
            return [file join $root _proj_10g notes p11_build_0x2C_20261018 hls_archive_single_ip]
        }
        p2_dual_max3 {
            return [file join $root _proj_10g notes p11_p3_build_20261019 hls_archive_p2_dual_ip_max3]
        }
        p3_dual_max8 {
            return [file join $root _proj_10g notes p11_p3_build_20261019 hls_archive_p3_dual_ip_max8]
        }
        p11fix_fin {
            # 0x3C: P3 网表 + P11_FIN_FIX=1（零板→对端数据的 FIN 直接释放）。
            # 归档由 hls/run_hls.bat 重新综合后拷入（见 p11_synfix_20261105/DESIGN_v2.md §3）。
            return [file join $root _proj_10g notes p11_synfix_20261105 hls_archive_p11fix_fin]
        }
        p11fix_fin_r1 {
            # R1 (2026-11-08): p11fix_fin + i_slot_dead[7:0] 端口（半开槽释放）。
            # 端口存在性由 p11_slot_dead_hits + 构建脚本硬门检查。
            return [file join $root _proj_10g notes p11_synfix_20261105 hls_archive_p11fix_fin_r1]
        }
        p11fix_fin_r1_r3b {
            # R3 (2026-11-29): p11fix_fin_r1 + P11_R3_1B=1（2 深 TCP 控制帧 pending
            #   队列 R3-1a + pending 补做前移/同 pass 互斥门 R3-1b）。
            #   csim 判据（gates/csim_r3）：Arm B2 由 1/2 → 2/2，其余臂逐字不变。
            #   同样带 i_slot_dead[7:0] 端口 ⇒ 构建脚本自动加 P11_HLS_SLOT_DEAD=1。
            return [file join $root _proj_10g notes p11_synfix_20261105 hls_archive_p11fix_fin_r1_r3b]
        }
        p11fix_fin_r1_r3b2 {
            # R3-2b (2026-11-29): p11fix_fin_r1_r3b + P11_R3_2B=1（FIN 精确 seq 校验；
            #   混合数据 FIN 误拒由 RST 无校验分支兜底，审阅 M-2②）。
            #   csim：gates/csim_r3 的 FS1–FS4R 臂（需 FIN_FIX=1）。
            return [file join $root _proj_10g notes p11_synfix_20261105 hls_archive_p11fix_fin_r1_r3b2]
        }
        default { return "" }
    }
}

# 按配置给默认变体 (env 显式指定的优先)
proc p11_default_variant {cfg} {
    switch -- $cfg {
        c1      { return "c1" }
        c2      { return "c1" }
        c3      { return "p2_dual_max3" }
        c4      { return "p3_dual_max8" }
        default { return "" }
    }
}

# 统计 HLS 网表里 i_tcp_adv_wnd 的出现次数 (只看 udp_echo.v 顶层端口)
proc p11_adv_wnd_hits {hls_dir} {
    set f [file join $hls_dir udp_echo.v]
    if {![file exists $f]} { return -1 }
    set fh [open $f r]
    set txt [read $fh]
    close $fh
    return [regexp -all {i_tcp_adv_wnd} $txt]
}

# R1 (2026-11-08): 统计 i_slot_dead 端口出现次数 (新变体 p11fix_fin_r1 必须 >0;
#   旧变体必须 =0)。构建脚本在 p11_hls_variant_dir 之后调用并做硬门。
proc p11_slot_dead_hits {hls_dir} {
    set f [file join $hls_dir udp_echo.v]
    if {![file exists $f]} { return -1 }
    set fh [open $f r]
    set txt [read $fh]
    close $fh
    return [regexp -all {i_slot_dead} $txt]
}
