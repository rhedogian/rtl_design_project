
################################################################################
# CADENCE GENUS: Logic Synthesis Tool
################################################################################

#------------------------------------------------------------------------------
# 1. Technology Libraries
#------------------------------------------------------------------------------

set LIB_PATH /w/apps4/Synopsys/TSMC/CAD_TSMC-16-ADFP-FFC_Muse/Executable_Package/Collaterals/IP/stdcell/N16ADFP_StdCell/NLDM

set LIB_SLOW $LIB_PATH/N16ADFP_StdCellss0p72v125c.lib
set LIB_FAST $LIB_PATH/N16ADFP_StdCellff0p88vm40c.lib

# Genus requires Liberty (.lib) or supported compiled library formats.
# Use the Liberty files corresponding to your DC .db libraries.

set_db init_lib_search_path $LIB_PATH
set_db library [list $LIB_SLOW $LIB_FAST]

#------------------------------------------------------------------------------
# 2. Read RTL and Elaborate
#------------------------------------------------------------------------------

# TODO: Set your design name.
set DESIGN_NAME new_kogge_stone_64

# TODO: Set your verilog file.
read_hdl -language v2001 new_kogge_stone_64.v


elaborate $DESIGN_NAME

current_design $DESIGN_NAME

check_design -unresolved

#------------------------------------------------------------------------------
# 3. Timing Constraints - Combinational Adder
#------------------------------------------------------------------------------

# Target maximum combinational delay (ns)
set TMAX 1.0

# Constrain all input-to-output paths
set_max_delay $TMAX -from [all_inputs] -to [all_outputs]

#------------------------------------------------------------------------------
# 4. Synthesis Settings
#------------------------------------------------------------------------------

# High effort synthesis
set_db syn_generic_effort high
set_db syn_map_effort high
set_db syn_opt_effort high

# Flatten hierarchy
set_db auto_ungroup both

# Area optimization
# No explicit maximum area: optimize subject to timing constraints.

#------------------------------------------------------------------------------
# 5. Logic Synthesis
#------------------------------------------------------------------------------

syn_generic

syn_map

syn_opt

#------------------------------------------------------------------------------
# 6. Reports
#------------------------------------------------------------------------------

file mkdir reports

#report_timing -max -max_paths 10 > reports/Design.setuptiming
#report_timing -min -max_paths 10 > reports/Design.holdtiming
report_timing -max_paths 20 -nworst 2 > reports/Design_64.timing

report_area > reports/Design_64.area
report_power > reports/Design_64.power
report_gates > reports/Design_64.resources

check_design -unresolved > reports/Design_64.check_design

#------------------------------------------------------------------------------
# 7. Output Files
#------------------------------------------------------------------------------

file mkdir outputs

write_hdl > outputs/${DESIGN_NAME}.vg

write_sdf > outputs/${DESIGN_NAME}.sdf

write_sdc > outputs/${DESIGN_NAME}.sdc

#------------------------------------------------------------------------------
# 8. Finish
#------------------------------------------------------------------------------

puts "============================================================"
puts "GENUS SYNTHESIS COMPLETED"
puts "Design: $DESIGN_NAME"
puts "Max Logic Delay: $TMAX ns"
puts "============================================================"
