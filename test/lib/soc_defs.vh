// macros que deben existir ANTES de incluir tb_common.vh dentro de femto_TB
`define PMEM flash0.memory
`define DUMP_SCOPE  $dumpvars(0, femto_TB.uut); $dumpvars(1, femto_TB.flash0, femto_TB.ram0, femto_TB.umon, femto_TB);
