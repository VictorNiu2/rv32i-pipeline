// -----------------------------------------------------------------------------
// rv_regfile.sv - 32 x 32-bit register file, 2 read ports / 1 write port
//
// Writes happen at the end of WB; reads happen in ID. The internal bypass
// returns the value being written this cycle, so an instruction in ID sees
// the result of the instruction in WB ("write in first half, read in second
// half" in textbook terms). This removes the need for a WB->ID forward path.
// -----------------------------------------------------------------------------
module rv_regfile (
  input  logic        clk,
  input  logic        rst,
  input  logic [4:0]  raddr1,
  output logic [31:0] rdata1,
  input  logic [4:0]  raddr2,
  output logic [31:0] rdata2,
  input  logic        we,
  input  logic [4:0]  waddr,
  input  logic [31:0] wdata
);

  logic [31:0] regs [32];

  always_ff @(posedge clk) begin
    if (rst) begin
      for (int i = 0; i < 32; i++) regs[i] <= '0;
    end else if (we && waddr != 5'd0) begin
      regs[waddr] <= wdata;
    end
  end

  always_comb begin
    if (raddr1 == 5'd0)                rdata1 = '0;
    else if (we && waddr == raddr1)    rdata1 = wdata;
    else                               rdata1 = regs[raddr1];

    if (raddr2 == 5'd0)                rdata2 = '0;
    else if (we && waddr == raddr2)    rdata2 = wdata;
    else                               rdata2 = regs[raddr2];
  end

endmodule
