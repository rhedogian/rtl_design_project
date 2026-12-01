
set DESIGN_NAME Project_Top
set LIB_PATH /w/apps4/Synopsys/TSMC/CAD_TSMC-16-ADFP-FFC_Muse/Executable_Package/Collaterals/IP/stdcell/N16ADFP_StdCell/NLDM
set_db init_lib_search_path $LIB_PATH

# For the final baseline, set this environment variable to the full path
# of the course-approved nominal 0.8 V Liberty file before starting Genus.
if {[info exists ::env(M216A_BASELINE_LIB)]} {
    set libs [list $::env(M216A_BASELINE_LIB)]
} else {
    set libs [list $LIB_PATH/N16ADFP_StdCellss0p72v125c.lib \
                   $LIB_PATH/N16ADFP_StdCellff0p88vm40c.lib]
    puts "Preliminary run using the original adder libraries (0.72/0.88 V)."
}
set_db library $libs
puts "Library files: $libs"

read_hdl -language v2001 Project_Top.v
elaborate $DESIGN_NAME
current_design $DESIGN_NAME
check_design -unresolved

# Clock and uncertainty are expressed in ps.
set_time_unit -picoseconds
create_clock -name clk -period 600 [get_ports clk]
set_clock_uncertainty 20 [get_clocks clk]

# Add course input/output delays, driver, output loads, and any specified
# reset constraints here. Convert time values to ps when entering them here.
# Apply input data delays to request inputs, excluding clk and reset_n.

file mkdir reports
file mkdir outputs
report_clocks > reports/Project_Top.clocks
check_timing_intent > reports/Project_Top.constraints

# Retain the previous script's synthesis effort and keep block hierarchy.
set_db syn_generic_effort high
set_db syn_map_effort high
set_db syn_opt_effort high
set_db auto_ungroup none

syn_generic
syn_map
syn_opt

report_timing -max_paths 20 -nworst 2 > reports/Project_Top.setup
report_timing -early -max_paths 20 > reports/Project_Top.hold
report_area > reports/Project_Top.area
report_power > reports/Project_Top.power
report_gates > reports/Project_Top.resources
check_design -unresolved > reports/Project_Top.check_design
write_hdl > outputs/Project_Top.vg
write_sdf > outputs/Project_Top.sdf
write_sdc > outputs/Project_Top.sdc
