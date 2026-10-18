// -----------------------------------------------------------------------------
// rv_hazard_unit.sv - stall / flush control
//
//   * Load-use hazard: the instruction in ID needs a register that the load in
//     EX has not read from memory yet. Hold PC and IF/ID for one cycle and
//     insert a bubble into ID/EX.
//   * Control hazard: branches and jumps resolve in EX (predict not-taken).
//     On a redirect, the two younger instructions in IF and ID are squashed.
//   * Halt: ECALL/EBREAK/illegal in EX squashes younger instructions the same
//     way and the core stops fetching.
//
// Flush semantics: flush_id loads a bubble into IF/ID, flush_ex loads a bubble
// into ID/EX on the next clock edge.
// -----------------------------------------------------------------------------
module rv_hazard_unit (
  input  logic       id_valid,
  input  logic [4:0] id_rs1,
  input  logic [4:0] id_rs2,
  input  logic       id_uses_rs1,
  input  logic       id_uses_rs2,
  input  logic       ex_mem_read,
  input  logic [4:0] ex_rd,
  input  logic       ex_redirect,
  input  logic       ex_halt,
  output logic       load_use,
  output logic       stall_if,
  output logic       stall_id,
  output logic       flush_id,
  output logic       flush_ex
);

  assign load_use = id_valid && ex_mem_read && ex_rd != 5'd0 &&
                    ((id_uses_rs1 && id_rs1 == ex_rd) ||
                     (id_uses_rs2 && id_rs2 == ex_rd));

  always_comb begin
    stall_if = 1'b0;
    stall_id = 1'b0;
    flush_id = 1'b0;
    flush_ex = 1'b0;

    if (ex_redirect || ex_halt) begin
      // Older instruction in EX changes control flow: the stalled instruction
      // (if any) is on the wrong path anyway, so the flush takes priority.
      flush_id = 1'b1;
      flush_ex = 1'b1;
    end else if (load_use) begin
      stall_if = 1'b1;
      stall_id = 1'b1;
      flush_ex = 1'b1;
    end
  end

endmodule
