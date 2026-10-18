// -----------------------------------------------------------------------------
// Interfaces between rv_core and the UVM testbench
// -----------------------------------------------------------------------------

// Instruction fetch port. The core expects a combinational read; the imem
// responder drives rdata on the falling edge, half a cycle after addr changes.
interface rv_imem_if (input logic clk, input logic rst);

  logic [31:0] addr;
  logic [31:0] rdata;

  a_fetch_aligned: assert property (@(posedge clk) disable iff (rst) addr[1:0] == 2'b00)
    else $error("instruction fetch from misaligned PC %h", addr);

endinterface


// Data memory port (same timing as the instruction port, writes on posedge).
interface rv_dmem_if (input logic clk, input logic rst);

  logic [31:0] addr;
  logic        re;
  logic        we;
  logic [3:0]  be;
  logic [31:0] wdata;
  logic [31:0] rdata;

  clocking mon_cb @(posedge clk);
    input rst, addr, re, we, be, wdata, rdata;
  endclocking

  a_not_rd_and_wr: assert property (@(posedge clk) disable iff (rst) !(re && we))
    else $error("data port read and write in the same cycle");

  a_word_be: assert property (@(posedge clk) disable iff (rst)
      we && be == 4'b1111 |-> addr[1:0] == 2'b00)
    else $error("word store to misaligned address %h", addr);

  a_half_be: assert property (@(posedge clk) disable iff (rst)
      we && (be == 4'b0011 || be == 4'b1100) |-> be == (4'b0011 << addr[1:0]))
    else $error("halfword store byte enables %b do not match address %h", be, addr);

  a_byte_be: assert property (@(posedge clk) disable iff (rst)
      we && $onehot(be) |-> be == (4'b0001 << addr[1:0]))
    else $error("byte store byte enables %b do not match address %h", be, addr);

  a_be_shape: assert property (@(posedge clk) disable iff (rst)
      we |-> be inside {4'b0001, 4'b0010, 4'b0100, 4'b1000, 4'b0011, 4'b1100, 4'b1111})
    else $error("illegal byte-enable pattern %b", be);

endinterface


// Retirement port: one entry per instruction leaving WB.
interface rv_commit_if (input logic clk, input logic rst);

  logic        valid;
  logic [31:0] pc;
  logic [31:0] instr;
  logic        rd_we;
  logic [4:0]  rd;
  logic [31:0] rd_data;
  logic        mem_we;
  logic [31:0] mem_addr;
  logic [31:0] mem_data;
  logic [2:0]  mem_funct3;
  logic        halted;
  logic        trap_illegal;

  clocking mon_cb @(posedge clk);
    input rst, valid, pc, instr, rd_we, rd, rd_data, mem_we, mem_addr, mem_data, mem_funct3;
  endclocking

  a_quiet_after_halt: assert property (@(posedge clk) disable iff (rst) halted |-> !valid)
    else $error("instruction retired after the core halted");

  a_no_x0_write: assert property (@(posedge clk) disable iff (rst) valid && rd_we |-> rd != 5'd0)
    else $error("retired write to x0");

endinterface


// White-box probe of pipeline control, wired hierarchically in tb_top.
// Only used for coverage; all checking is done at the architectural ports.
interface rv_pipe_if (input logic clk, input logic rst);

  logic        id_valid;
  logic [31:0] id_instr;
  logic        ex_valid;
  logic [31:0] ex_instr;
  logic        mem_valid;
  logic [31:0] mem_instr;
  logic        load_use;
  logic        redirect;
  logic [1:0]  fwd_a;      // rv_pkg::fwd_sel_e
  logic [1:0]  fwd_b;
  logic        rf_we;
  logic [4:0]  rf_waddr;

  clocking mon_cb @(posedge clk);
    input rst, id_valid, id_instr, ex_valid, ex_instr, mem_valid, mem_instr,
          load_use, redirect, fwd_a, fwd_b, rf_we, rf_waddr;
  endclocking

endinterface
