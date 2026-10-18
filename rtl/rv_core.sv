// -----------------------------------------------------------------------------
// rv_core.sv - classic 5-stage in-order RV32I pipeline
//
//    IF ──▶ ID ──▶ EX ──▶ MEM ──▶ WB
//    │      │      │       │       │
//    PC    decode  ALU    dmem    regfile write
//    imem  regfile branch
//          read    resolve
//
// Hazards
//   * RAW data hazards: forwarding EX/MEM->EX and MEM/WB->EX, plus a
//     write-through register file for WB->ID.
//   * Load-use: 1-cycle stall + bubble (rv_hazard_unit).
//   * Control: static predict-not-taken, resolved in EX, 2-cycle penalty.
//
// Memories are combinational-read (see rv_imem / rv_dmem), so instruction
// fetch completes in IF and load data is available at the end of MEM.
// -----------------------------------------------------------------------------
module rv_core
  import rv_pkg::*;
#(
  parameter logic [31:0] RESET_PC = 32'h0000_0000
) (
  input  logic        clk,
  input  logic        rst,

  // Instruction memory
  output logic [31:0] imem_addr,
  input  logic [31:0] imem_rdata,

  // Data memory
  output logic [31:0] dmem_addr,
  output logic        dmem_re,
  output logic        dmem_we,
  output logic [3:0]  dmem_be,
  output logic [31:0] dmem_wdata,
  input  logic [31:0] dmem_rdata,

  // Status
  output logic        halted,        // ECALL/EBREAK/illegal has retired
  output logic        trap_illegal,  // ...and it was an illegal instruction

  // Retirement trace: one entry per instruction leaving WB (for verification)
  output logic        commit_valid,
  output logic [31:0] commit_pc,
  output logic [31:0] commit_instr,
  output logic        commit_rd_we,
  output logic [4:0]  commit_rd,
  output logic [31:0] commit_rd_data,
  output logic        commit_mem_we,
  output logic [31:0] commit_mem_addr,
  output logic [31:0] commit_mem_data,
  output logic [2:0]  commit_mem_funct3
);

  // ---------------------------------------------------------------------------
  // State
  // ---------------------------------------------------------------------------
  logic [31:0] pc_q;
  logic        fetch_halted_q;

  if_id_t  if_id_q;
  id_ex_t  id_ex_q;
  ex_mem_t ex_mem_q;
  mem_wb_t mem_wb_q;

  // Cross-stage signals
  logic        stall_if, stall_id, flush_id, flush_ex, load_use;
  logic        ex_redirect, ex_halt;
  logic [31:0] ex_target;
  logic [31:0] wb_data;
  logic        wb_we;

  // ===========================================================================
  // IF - instruction fetch
  // ===========================================================================
  assign imem_addr = pc_q;

  always_ff @(posedge clk) begin
    if (rst) begin
      pc_q           <= RESET_PC;
      fetch_halted_q <= 1'b0;
    end else begin
      if (ex_halt) fetch_halted_q <= 1'b1;

      if (ex_redirect)
        pc_q <= ex_target;
      else if (!stall_if && !fetch_halted_q && !ex_halt)
        pc_q <= pc_q + 32'd4;
    end
  end

  always_ff @(posedge clk) begin
    if (rst || flush_id) begin
      if_id_q.valid <= 1'b0;
      if_id_q.pc    <= '0;
      if_id_q.instr <= INSTR_NOP;
    end else if (!stall_id) begin
      if_id_q.valid <= !fetch_halted_q;
      if_id_q.pc    <= pc_q;
      if_id_q.instr <= imem_rdata;
    end
  end

  // ===========================================================================
  // ID - decode, register read, hazard detection
  // ===========================================================================
  ctrl_t       id_ctrl;
  logic [31:0] id_imm;
  logic [4:0]  id_rs1, id_rs2, id_rd;
  logic [2:0]  id_funct3;
  logic        id_uses_rs1, id_uses_rs2;
  logic [31:0] id_rs1_data, id_rs2_data;

  rv_decoder u_decoder (
    .instr    (if_id_q.instr),
    .ctrl     (id_ctrl),
    .imm      (id_imm),
    .rs1      (id_rs1),
    .rs2      (id_rs2),
    .rd       (id_rd),
    .funct3   (id_funct3),
    .uses_rs1 (id_uses_rs1),
    .uses_rs2 (id_uses_rs2)
  );

  rv_regfile u_regfile (
    .clk    (clk),
    .rst    (rst),
    .raddr1 (id_rs1),
    .rdata1 (id_rs1_data),
    .raddr2 (id_rs2),
    .rdata2 (id_rs2_data),
    .we     (wb_we),
    .waddr  (mem_wb_q.rd),
    .wdata  (wb_data)
  );

  rv_hazard_unit u_hazard (
    .id_valid    (if_id_q.valid),
    .id_rs1      (id_rs1),
    .id_rs2      (id_rs2),
    .id_uses_rs1 (id_uses_rs1),
    .id_uses_rs2 (id_uses_rs2),
    .ex_mem_read (id_ex_q.valid && id_ex_q.ctrl.mem_read),
    .ex_rd       (id_ex_q.rd),
    .ex_redirect (ex_redirect),
    .ex_halt     (ex_halt),
    .load_use    (load_use),
    .stall_if    (stall_if),
    .stall_id    (stall_id),
    .flush_id    (flush_id),
    .flush_ex    (flush_ex)
  );

  always_ff @(posedge clk) begin
    if (rst || flush_ex) begin
      id_ex_q <= '0;  // bubble
    end else begin
      id_ex_q.valid    <= if_id_q.valid;
      id_ex_q.pc       <= if_id_q.pc;
      id_ex_q.instr    <= if_id_q.instr;
      id_ex_q.ctrl     <= if_id_q.valid ? id_ctrl : '0;
      id_ex_q.funct3   <= id_funct3;
      id_ex_q.rs1      <= id_rs1;
      id_ex_q.rs2      <= id_rs2;
      id_ex_q.rd       <= id_rd;
      id_ex_q.rs1_data <= id_rs1_data;
      id_ex_q.rs2_data <= id_rs2_data;
      id_ex_q.imm      <= id_imm;
    end
  end

  // ===========================================================================
  // EX - forwarding, ALU, branch resolution
  // ===========================================================================
  fwd_sel_e    fwd_a, fwd_b;
  logic [31:0] ex_rs1, ex_rs2;
  logic [31:0] ex_op_a, ex_op_b;
  logic [31:0] ex_alu_y;
  logic [31:0] ex_result;

  rv_forward_unit u_forward (
    .ex_rs1        (id_ex_q.rs1),
    .ex_rs2        (id_ex_q.rs2),
    .mem_reg_write (ex_mem_q.valid && ex_mem_q.ctrl.reg_write),
    .mem_rd        (ex_mem_q.rd),
    .wb_reg_write  (wb_we),
    .wb_rd         (mem_wb_q.rd),
    .fwd_a         (fwd_a),
    .fwd_b         (fwd_b)
  );

  always_comb begin
    case (fwd_a)
      FWD_EXMEM: ex_rs1 = ex_mem_q.result;
      FWD_MEMWB: ex_rs1 = wb_data;
      default:   ex_rs1 = id_ex_q.rs1_data;
    endcase

    case (fwd_b)
      FWD_EXMEM: ex_rs2 = ex_mem_q.result;
      FWD_MEMWB: ex_rs2 = wb_data;
      default:   ex_rs2 = id_ex_q.rs2_data;
    endcase

    case (id_ex_q.ctrl.opa_sel)
      OPA_PC:   ex_op_a = id_ex_q.pc;
      OPA_ZERO: ex_op_a = '0;
      default:  ex_op_a = ex_rs1;
    endcase

    ex_op_b = (id_ex_q.ctrl.opb_sel == OPB_IMM) ? id_ex_q.imm : ex_rs2;
  end

  rv_alu u_alu (
    .op (id_ex_q.ctrl.alu_op),
    .a  (ex_op_a),
    .b  (ex_op_b),
    .y  (ex_alu_y)
  );

  rv_branch_unit u_branch (
    .valid    (id_ex_q.valid),
    .ctrl     (id_ex_q.ctrl),
    .funct3   (id_ex_q.funct3),
    .pc       (id_ex_q.pc),
    .imm      (id_ex_q.imm),
    .rs1      (ex_rs1),
    .rs2      (ex_rs2),
    .redirect (ex_redirect),
    .target   (ex_target)
  );

  assign ex_halt   = id_ex_q.valid && (id_ex_q.ctrl.halt || id_ex_q.ctrl.illegal);
  assign ex_result = (id_ex_q.ctrl.jal || id_ex_q.ctrl.jalr) ? id_ex_q.pc + 32'd4 : ex_alu_y;

  always_ff @(posedge clk) begin
    if (rst) begin
      ex_mem_q <= '0;
    end else begin
      ex_mem_q.valid      <= id_ex_q.valid;
      ex_mem_q.pc         <= id_ex_q.pc;
      ex_mem_q.instr      <= id_ex_q.instr;
      ex_mem_q.ctrl       <= id_ex_q.ctrl;
      ex_mem_q.funct3     <= id_ex_q.funct3;
      ex_mem_q.rd         <= id_ex_q.rd;
      ex_mem_q.result     <= ex_result;
      ex_mem_q.store_data <= ex_rs2;
    end
  end

  // ===========================================================================
  // MEM - data memory access (naturally aligned accesses only)
  // ===========================================================================
  logic [1:0]  mem_byte_off;
  logic [31:0] mem_shifted;
  logic [31:0] mem_load_data;

  assign dmem_addr    = ex_mem_q.result;
  assign dmem_re      = ex_mem_q.valid && ex_mem_q.ctrl.mem_read;
  assign dmem_we      = ex_mem_q.valid && ex_mem_q.ctrl.mem_write;
  assign mem_byte_off = ex_mem_q.result[1:0];

  // Store: replicate data across byte lanes, select lanes with byte enables
  always_comb begin
    case (ex_mem_q.funct3[1:0])
      2'b00: begin
        dmem_wdata = {4{ex_mem_q.store_data[7:0]}};
        dmem_be    = 4'b0001 << mem_byte_off;
      end
      2'b01: begin
        dmem_wdata = {2{ex_mem_q.store_data[15:0]}};
        dmem_be    = 4'b0011 << mem_byte_off;
      end
      default: begin
        dmem_wdata = ex_mem_q.store_data;
        dmem_be    = 4'b1111;
      end
    endcase
    if (!dmem_we) dmem_be = 4'b0000;
  end

  // Load: shift the addressed byte/half down, then sign or zero extend
  assign mem_shifted = dmem_rdata >> {mem_byte_off, 3'b000};

  always_comb begin
    case (ex_mem_q.funct3)
      F3_B:    mem_load_data = {{24{mem_shifted[7]}},  mem_shifted[7:0]};
      F3_H:    mem_load_data = {{16{mem_shifted[15]}}, mem_shifted[15:0]};
      F3_BU:   mem_load_data = {24'b0, mem_shifted[7:0]};
      F3_HU:   mem_load_data = {16'b0, mem_shifted[15:0]};
      default: mem_load_data = dmem_rdata;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      mem_wb_q <= '0;
    end else begin
      mem_wb_q.valid      <= ex_mem_q.valid;
      mem_wb_q.pc         <= ex_mem_q.pc;
      mem_wb_q.instr      <= ex_mem_q.instr;
      mem_wb_q.ctrl       <= ex_mem_q.ctrl;
      mem_wb_q.funct3     <= ex_mem_q.funct3;
      mem_wb_q.rd         <= ex_mem_q.rd;
      mem_wb_q.result     <= ex_mem_q.result;
      mem_wb_q.load_data  <= mem_load_data;
      mem_wb_q.store_data <= ex_mem_q.store_data;
    end
  end

  // ===========================================================================
  // WB - register write back
  // ===========================================================================
  assign wb_data = mem_wb_q.ctrl.mem_read ? mem_wb_q.load_data : mem_wb_q.result;
  assign wb_we   = mem_wb_q.valid && mem_wb_q.ctrl.reg_write;

  always_ff @(posedge clk) begin
    if (rst) begin
      halted       <= 1'b0;
      trap_illegal <= 1'b0;
    end else if (mem_wb_q.valid && (mem_wb_q.ctrl.halt || mem_wb_q.ctrl.illegal)) begin
      halted       <= 1'b1;
      trap_illegal <= mem_wb_q.ctrl.illegal;
    end
  end

  // ===========================================================================
  // Retirement trace
  // ===========================================================================
  assign commit_valid      = mem_wb_q.valid && !halted;
  assign commit_pc         = mem_wb_q.pc;
  assign commit_instr      = mem_wb_q.instr;
  assign commit_rd_we      = wb_we && mem_wb_q.rd != 5'd0;
  assign commit_rd         = mem_wb_q.rd;
  assign commit_rd_data    = wb_data;
  assign commit_mem_we     = mem_wb_q.ctrl.mem_write;
  assign commit_mem_addr   = mem_wb_q.result;
  assign commit_mem_data   = mem_wb_q.store_data;
  assign commit_mem_funct3 = mem_wb_q.funct3;

endmodule
