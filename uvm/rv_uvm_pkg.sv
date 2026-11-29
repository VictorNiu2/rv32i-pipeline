// -----------------------------------------------------------------------------
// rv_uvm_pkg.sv - UVM environment for rv_core
//
// Memory map constants shared by the agents and reference models, then every
// class of the environment in dependency order. See docs/verification.md.
// -----------------------------------------------------------------------------
package rv_uvm_pkg;

  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // Memory map of rv_soc
  localparam bit [31:0]   RESET_PC   = 32'h0000_0000;
  localparam int unsigned IMEM_WORDS = 4096;            // 16 KiB at 0x0000_0000
  localparam bit [31:0]   DMEM_BASE  = 32'h0001_0000;
  localparam int unsigned DMEM_WORDS = 4096;            // 16 KiB at 0x0001_0000

  `uvm_analysis_imp_decl(_commit)
  `uvm_analysis_imp_decl(_dmem)
  `uvm_analysis_imp_decl(_pipe)

  `include "rv_isa.sv"
  `include "rv_mem_model.sv"
  `include "rv_items.sv"
  `include "rv_agents.sv"
  `include "rv_ref_model.sv"
  `include "rv_iss.sv"
  `include "rv_spike_ref.sv"
  `include "rv_scoreboard.sv"
  `include "rv_coverage.sv"
  `include "rv_env.sv"
  `include "rv_gen.sv"
  `include "rv_test_lib.sv"

endpackage
