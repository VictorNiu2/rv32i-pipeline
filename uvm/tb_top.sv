// -----------------------------------------------------------------------------
// tb_top.sv - UVM top: clock, reset, rv_core (the DUT) and its interfaces
//
// rv_core is instantiated without memories; the imem/dmem agents respond on
// imem_if/dmem_if. pipe_if carries white-box probes used only for coverage.
// -----------------------------------------------------------------------------
module tb_top;

  import uvm_pkg::*;
  import rv_uvm_pkg::*;

  logic clk = 1'b0;
  logic rst = 1'b1;

  always #5ns clk = ~clk;  // 100 MHz

  initial begin
    repeat (5) @(posedge clk);
    rst <= 1'b0;
  end

  rv_imem_if   imem_if   (.clk(clk), .rst(rst));
  rv_dmem_if   dmem_if   (.clk(clk), .rst(rst));
  rv_commit_if commit_if (.clk(clk), .rst(rst));
  rv_pipe_if   pipe_if   (.clk(clk), .rst(rst));

  rv_core dut (
    .clk               (clk),
    .rst               (rst),
    .imem_addr         (imem_if.addr),
    .imem_rdata        (imem_if.rdata),
    .dmem_addr         (dmem_if.addr),
    .dmem_re           (dmem_if.re),
    .dmem_we           (dmem_if.we),
    .dmem_be           (dmem_if.be),
    .dmem_wdata        (dmem_if.wdata),
    .dmem_rdata        (dmem_if.rdata),
    .halted            (commit_if.halted),
    .trap_illegal      (commit_if.trap_illegal),
    .commit_valid      (commit_if.valid),
    .commit_pc         (commit_if.pc),
    .commit_instr      (commit_if.instr),
    .commit_rd_we      (commit_if.rd_we),
    .commit_rd         (commit_if.rd),
    .commit_rd_data    (commit_if.rd_data),
    .commit_mem_we     (commit_if.mem_we),
    .commit_mem_addr   (commit_if.mem_addr),
    .commit_mem_data   (commit_if.mem_data),
    .commit_mem_funct3 (commit_if.mem_funct3)
  );

  // White-box probes for pipeline coverage
  assign pipe_if.id_valid  = dut.if_id_q.valid;
  assign pipe_if.id_instr  = dut.if_id_q.instr;
  assign pipe_if.ex_valid  = dut.id_ex_q.valid;
  assign pipe_if.ex_instr  = dut.id_ex_q.instr;
  assign pipe_if.mem_valid = dut.ex_mem_q.valid;
  assign pipe_if.mem_instr = dut.ex_mem_q.instr;
  assign pipe_if.load_use  = dut.load_use;
  assign pipe_if.redirect  = dut.ex_redirect;
  assign pipe_if.fwd_a     = dut.fwd_a;
  assign pipe_if.fwd_b     = dut.fwd_b;
  assign pipe_if.rf_we     = dut.wb_we;
  assign pipe_if.rf_waddr  = dut.mem_wb_q.rd;

  // Waveforms: run with +WAVES (make uvm WAVES=1), then open waves.fst.
  initial begin
    if ($test$plusargs("WAVES")) begin
      $dumpfile("waves.fst");
      $dumpvars(0, tb_top);
    end
  end

  initial begin
    uvm_config_db#(virtual rv_imem_if)::set(null, "uvm_test_top.*", "imem_vif", imem_if);
    uvm_config_db#(virtual rv_dmem_if)::set(null, "uvm_test_top.*", "dmem_vif", dmem_if);
    // "uvm_test_top*" (no dot): the test itself also waits on commit_if.halted
    uvm_config_db#(virtual rv_commit_if)::set(null, "uvm_test_top*", "commit_vif", commit_if);
    uvm_config_db#(virtual rv_pipe_if)::set(null, "uvm_test_top.*", "pipe_vif", pipe_if);
    uvm_root::get().set_timeout(20ms, 1);
    run_test();
  end

endmodule
