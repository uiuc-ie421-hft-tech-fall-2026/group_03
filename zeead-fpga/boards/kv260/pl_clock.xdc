# Linux firmware supplies nominal 100 MHz PL0 from IOPLL. The PS IP's rounded
# reference-clock metadata differs by a few Hz; constrain the nominal physical
# input here. The Clocking Wizard derives the requested compute/AXI clock from
# this input, and its locked signal holds the downstream design in reset.
# This repository-owned constraint is read after the IP XDC.
set pl0_pin [get_pins -hierarchical -filter {REF_PIN_NAME == PLCLK[0]}]
create_clock -name clk_pl_0 -period 10.000 $pl0_pin
