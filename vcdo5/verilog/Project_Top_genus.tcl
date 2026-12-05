# Run in Genus Common UI: genus -files Project_Top_genus.tcl
set root [file dirname [file normalize [info script]]]
set rpt [file join $root reports]
set out [file join $root outputs]
file mkdir $rpt $out

set libdir /w/apps4/Synopsys/TSMC/CAD_TSMC-16-ADFP-FFC_Muse/Executable_Package/Collaterals/IP/stdcell/N16ADFP_StdCell/NLDM
set_db init_lib_search_path $libdir
set_db library [list $libdir/N16ADFP_StdCellss0p72v125c.lib \
                     $libdir/N16ADFP_StdCellff0p88vm40c.lib]

# Optional activity from a 600 ps simulation, measured after reset through
# the last response. Set both fields for workload power; see read_vcd log
# for scope matches and annotation coverage.

set vcd_file [file join $root optimized_workload.vcd]
set vcd_scope "Project_tb/dut"

# Attempt 5: Enable automatic clock gating
set_db lp_insert_clock_gating true

set blocks {adder alu regfile fifo dispatcher power_ctrl}
set sources {Baseline_Adder Baseline_ALU Register_File Request_FIFO Dispatcher Power_Controller Project_Top}
foreach module $sources {
    read_hdl -language v2001 [file join $root ${module}.v]
}
elaborate Project_Top
current_design Project_Top
check_design -unresolved
set_time_unit -picoseconds
create_clock -name clk -period 600 [get_ports clk]
set_clock_uncertainty 20 [get_clocks clk]
# Slide 11.30 output load is interpreted as 1 pF (1000 fF).
set_load_unit -femtofarads
set nonclock_inputs [remove_from_collection [all_inputs] [get_ports clk]]
set output_ports [all_outputs]
# External input arrival times and output required times are unspecified.
set_load 1000 $output_ports

# N16 D2 flop and Q pin observed in the previous mapped setup report.
# Models the external flop output used on slide 11.31.
set_driving_cell -no_design_rule -lib_cell SDFQD2BWP16P90LVT -pin Q $nonclock_inputs
report_clocks > $rpt/Project_Top.clocks
check_timing_intent > $rpt/Project_Top.constraints

set_db auto_ungroup none
set_db syn_generic_effort high
set_db syn_map_effort high
set_db syn_opt_effort high
syn_generic
syn_map
syn_opt

if {[catch {report_clock_gating > $rpt/clock_gating.rpt} msg]} {
    puts "Clock gating report unavailable: $msg"
}


write_hdl > $out/Project_Top.vg
write_sdc > $out/Project_Top.sdc
write_sdf > $out/Project_Top.sdf
report_area > $rpt/hierarchy.area
report_timing -max_paths 20 -nworst 2 > $rpt/Project_Top.setup
if {$vcd_file ne ""} {
    if {$vcd_scope eq ""} {error "Set vcd_scope to the DUT hierarchy in the VCD"}
    read_vcd -static -vcd_scope $vcd_scope $vcd_file
    set activity VCD
} else {
    set activity vectorless
}
# Each report gets its own diagnostic if an option is unavailable.
proc save_report {path command} {
    if {[catch {uplevel 1 [concat $command [list > $path]]} msg]} {
        set f [open $path w]
        puts $f "Report unavailable: $msg"
        close $f
        puts "WARNING: $path: $msg"
        return 0
    }
    return 1
}
save_report $rpt/Project_Top.power {report_power}
save_report $rpt/blocks.power {report_power -by_hierarchy -unit uW}
foreach block $blocks {
    save_report $rpt/${block}.power [list report_power -inst /Project_Top/$block -unit uW -by_category]
}

# Each block receives the entire worst setup path ending at one of its
# registers, including launch clock-to-Q and cross-boundary logic.
foreach block $blocks {
    set regs [get_db insts ${block}/* -if {.is_sequential == true}]
    if {[llength $regs]} {
        save_report $rpt/${block}.setup [list report_timing -to $regs -max_paths 1]
    } else {
        set f [open $rpt/${block}.setup w]
        puts $f "No mapped registers found in $block"
        close $f
    }
}

# Top-only combinational logic has no capture register of its own. Report
# the worst constrained path passing through a directly owned cell output.
set other_pins {}
foreach inst [get_db insts] {
    set name [get_db $inst .name]
    if {[string first / $name] < 0} {
        foreach pin [get_db $inst .pins -if {.direction == out}] {
            lappend other_pins $pin
        }
    }
}
if {[llength $other_pins]} {
    save_report $rpt/other.setup [list report_timing -through $other_pins -max_paths 1]
} else {
    set f [open $rpt/other.setup w]
    puts $f "No mapped top-only cell outputs."
    close $f
}

# Assemble the course table from the native reports. Preserve raw reports
# if the installed release has a different table format.
proc read_text {path} {
    set f [open $path r]
    set text [read $f]
    close $f
    return $text
}
proc timing_values {path} {
    set text [read_text $path]
    set delay NA
    set slack NA
    regexp -line {^[ \t]*Data Path:[-+=]*[ \t]+([-+0-9.]+)} $text -> delay
    regexp -line {^[ \t]*Slack:=[ \t]+([-+0-9.]+)} $text -> slack
    return [list $delay $slack]
}
proc power_values {path} {
    set text [read_text $path]
    # Default report units vary. Convert the units printed by Genus to uW.
    if {![regexp -nocase {Power Unit[ \t]*:[ \t]*(W|mW|uW|nW|pW)\M} $text -> unit]} {
        puts "WARNING: Unknown power unit or missing report in $path"
        return {NA NA NA}
    }
    set scale [dict get {w 1000000 mw 1000 uw 1 nw 0.001 pw 0.000001} [string tolower $unit]]
    foreach line [split $text \n] {
        set cols [regexp -all -inline {\S+} $line]
        if {[string tolower [lindex $cols 0]] in {subtotal total} &&
            [string is double -strict [lindex $cols 1]] &&
            [string is double -strict [lindex $cols 2]] &&
            [string is double -strict [lindex $cols 3]]} {
            # Native order is leakage, internal, switching.
            return [list [expr {$scale*[lindex $cols 2]}] [expr {$scale*[lindex $cols 3]}] [expr {$scale*[lindex $cols 1]}]]
        }
    }
    puts "WARNING: Unrecognized power subtotal in $path"
    return {NA NA NA}
}
set rows [concat Project_Top $blocks]
foreach line [split [read_text $rpt/hierarchy.area] \n] {
    set cols [regexp -all -inline {\S+} $line]
    set name [file tail [lindex $cols 0]]
    if {$name ni $rows} {continue}
    # Top row may omit Module. Cell Count precedes Cell Area in both forms.
    set idx 1
    if {![string is integer -strict [lindex $cols $idx]]} {incr idx}
    if {[string is integer -strict [lindex $cols $idx]] &&
        [string is double -strict [lindex $cols [expr {$idx+1}]]]} {
        set area($name) [lindex $cols [expr {$idx+1}]]
    }
}
foreach block $rows {
    if {![info exists area($block)]} {error "Missing $block in hierarchy.area"}
    set power($block) [power_values $rpt/${block}.power]
}
# Other includes only the residual top-level logic and rounding of the
# printed hierarchical totals. Delays and slack are never subtracted.
set area(other) $area(Project_Top)
set power(other) $power(Project_Top)
foreach block $blocks {
    set area(other) [expr {$area(other) - $area($block)}]
    set residual {}
    foreach remaining $power(other) child $power($block) {
        if {$remaining eq "NA" || $child eq "NA"} {
            lappend residual NA
        } else {
            lappend residual [expr {$remaining - $child}]
        }
    }
    set power(other) $residual
}
set f [open $rpt/block_ppa.csv w]
puts $f "instance,cell_area_um2,data_path_ps,setup_slack_ps,internal_uW,switching_uW,leakage_uW,activity"
foreach block [concat $blocks other Project_Top] {
    puts $f [join [concat $block $area($block) [timing_values $rpt/${block}.setup] $power($block) $activity] ,]
}
close $f
puts "Wrote $rpt/block_ppa.csv ($activity power). NA means a result was unavailable; inspect the native reports."
