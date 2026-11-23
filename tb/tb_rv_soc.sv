// -----------------------------------------------------------------------------
// tb_rv_soc.sv - testbench for the 5-stage RV32I SoC
//
// Plusargs
//   +HEX=<file>         program image for $readmemh (required)
//   +TRACE=<file>       write one line per retired instruction
//   +MAX_CYCLES=<n>     timeout (default 200000)
//   +VCD                dump waves to wave.vcd
//
// Software convention: the program ends with ECALL and a0 == 0 means PASS.
//
// Define GATE_SIM when rv_core is a synthesized netlist: the testbench then
// uses only rv_core's ports (the stall/redirect counters need internals).
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module tb_rv_soc;

  localparam int IMEM_WORDS = 4096;

  logic clk = 1'b0;
  logic rst = 1'b1;
  logic halted, trap_illegal;

  always #5 clk = ~clk;

  rv_soc #(.IMEM_WORDS(IMEM_WORDS)) dut (
    .clk          (clk),
    .rst          (rst),
    .halted       (halted),
    .trap_illegal (trap_illegal)
  );

  // ---------------------------------------------------------------------------
  // Retirement trace + performance counters
  // ---------------------------------------------------------------------------
  int          fd = 0;
  longint      cycles = 0, instret = 0, load_use_stalls = 0, redirects = 0;
  logic [31:0] st_data;
  int          st_size;
  logic [31:0] a0 = '0;        // tracked from the retirement stream
  logic [31:0] last_pc = '0;

  always @(posedge clk) begin
    if (!rst && !halted) begin
      cycles++;
`ifndef GATE_SIM
      if (dut.u_core.load_use)    load_use_stalls++;
      if (dut.u_core.ex_redirect) redirects++;
`endif

      if (dut.u_core.commit_valid) begin
        instret++;
        last_pc = dut.u_core.commit_pc;
        if (dut.u_core.commit_rd_we && dut.u_core.commit_rd == 5'd10) a0 = dut.u_core.commit_rd_data;
        if (fd != 0) begin
          $fwrite(fd, "PC %h INSN %h", dut.u_core.commit_pc, dut.u_core.commit_instr);
          if (dut.u_core.commit_rd_we)
            $fwrite(fd, " W x%0d %h", dut.u_core.commit_rd, dut.u_core.commit_rd_data);
          if (dut.u_core.commit_mem_we) begin
            case (dut.u_core.commit_mem_funct3[1:0])
              2'b00:   begin st_size = 1; st_data = dut.u_core.commit_mem_data & 32'h0000_00ff; end
              2'b01:   begin st_size = 2; st_data = dut.u_core.commit_mem_data & 32'h0000_ffff; end
              default: begin st_size = 4; st_data = dut.u_core.commit_mem_data;                end
            endcase
            $fwrite(fd, " S %h %h %0d", dut.u_core.commit_mem_addr, st_data, st_size);
          end
          $fwrite(fd, "\n");
        end
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Main sequence
  // ---------------------------------------------------------------------------
  string       hex_file, trace_file;
  int          max_cycles = 200000;

  initial begin
    if (!$value$plusargs("HEX=%s", hex_file)) begin
      $display("ERROR: +HEX=<program.hex> is required");
      $finish;
    end
    if (!$value$plusargs("MAX_CYCLES=%d", max_cycles)) max_cycles = 200000;
    if ($value$plusargs("TRACE=%s", trace_file)) fd = $fopen(trace_file, "w");
    if ($test$plusargs("VCD")) begin
      $dumpfile("wave.vcd");
      $dumpvars(0, tb_rv_soc);
    end

    for (int i = 0; i < IMEM_WORDS; i++) dut.u_imem.mem[i] = 32'h0;
    $readmemh(hex_file, dut.u_imem.mem);

    repeat (3) @(posedge clk);
    rst <= 1'b0;

    while (!halted && cycles < max_cycles) @(posedge clk);
    @(posedge clk);
    if (fd != 0) begin $fclose(fd); fd = 0; end

    $display("------------------------------------------------------------");
    if (!halted) begin
      $display("TIMEOUT after %0d cycles (last retired pc=%h)", cycles, last_pc);
    end else begin
      $display("HALT     : %s", trap_illegal ? "illegal instruction" : "ecall/ebreak");
      $display("cycles   : %0d", cycles);
      $display("instret  : %0d", instret);
      $display("CPI      : %0.3f", real'(cycles) / real'(instret));
`ifndef GATE_SIM
      $display("load-use : %0d stall cycles", load_use_stalls);
      $display("redirects: %0d taken branches/jumps (2-cycle penalty each)", redirects);
`endif
      $display("a0       : 0x%h", a0);
      if (!trap_illegal && a0 == 32'd0) $display("TEST PASSED");
      else                              $display("TEST FAILED (a0=%0d)", a0);
    end
    $display("------------------------------------------------------------");
    $finish;
  end

endmodule
