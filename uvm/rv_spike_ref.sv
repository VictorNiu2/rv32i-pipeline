// Spike (riscv-isa-sim) as a lock-step reference model, through the DPI-C
// bridge in uvm/cosim/rv_spike_dpi.cc. Compiled only with +define+RV_SPIKE,
// which the Makefile sets when it finds Spike under SPIKE_HOME.
//
// Spike is an independent implementation of the RISC-V spec, so it catches
// spec misreadings that rv_iss (written alongside the RTL) would share.
// +SPIKE_LOG=<file> writes Spike's own commit log.
`ifdef RV_SPIKE

import "DPI-C" function int    rv_spike_init(string log_path);
import "DPI-C" function void   rv_spike_write_word(int addr, int data);
import "DPI-C" function int    rv_spike_step(output int pc, output int insn, output int rd,
                                             output int rd_data, output int mem_kind,
                                             output int mem_addr, output int mem_data,
                                             output int mem_size);
import "DPI-C" function int    rv_spike_get_reg(int r);
import "DPI-C" function string rv_spike_error();
import "DPI-C" function void   rv_spike_finish();

class rv_spike_ref extends rv_ref_model;

  `uvm_object_utils(rv_spike_ref)

  protected bit started;

  function new(string name = "rv_spike_ref");
    super.new(name);
  endfunction

  virtual function string tag();
    return "SPIKE";
  endfunction

  // Spike gets its copy of the program on the first step, after the test has
  // loaded it into the instruction memory model.
  protected function void start();
    string log_path = "";
    void'($value$plusargs("SPIKE_LOG=%s", log_path));
    if (rv_spike_init(log_path) != 0) `uvm_fatal("SPIKE", rv_spike_error())
    for (int unsigned i = 0; i < imem.words(); i++)
      rv_spike_write_word(4 * i, imem.read(4 * i));
    started = 1'b1;
    `uvm_info("SPIKE", {"Spike co-simulation started",
              log_path != "" ? {", commit log in ", log_path} : ""}, UVM_LOW)
  endfunction

  virtual function rv_commit_item step();
    rv_commit_item t = rv_commit_item::type_id::create("spike_expected");
    int pc, insn, rd, rd_data, mem_kind, mem_addr, mem_data, mem_size, status;

    if (!started) start();
    error     = "";
    acc_valid = 1'b0;

    status  = rv_spike_step(pc, insn, rd, rd_data, mem_kind, mem_addr, mem_data, mem_size);
    t.pc    = pc;
    t.instr = insn;

    if (status == 1) begin            // ECALL / EBREAK
      halted = 1'b1;
      return t;
    end
    if (status != 0) begin            // trap or bridge error
      error  = rv_spike_error();
      halted = 1'b1;
      return t;
    end

    if (rd != 0) begin
      t.rd_we   = 1'b1;
      t.rd      = rd;
      t.rd_data = rd_data;
    end
    if (mem_kind == 1) begin
      t.mem_addr = mem_addr;
      set_load_access(mem_addr);
    end else if (mem_kind == 2) begin
      t.mem_we   = 1'b1;
      t.mem_addr = mem_addr;
      t.mem_size = mem_size;
      t.mem_data = mem_data & rv_size_mask(mem_size);
      set_store_access(mem_addr, mem_size, mem_data);
    end
    return t;
  endfunction

  virtual function bit [31:0] get_reg(int unsigned r);
    return rv_spike_get_reg(r);
  endfunction

  virtual function void finish();
    if (started) rv_spike_finish();
  endfunction

endclass

`endif
