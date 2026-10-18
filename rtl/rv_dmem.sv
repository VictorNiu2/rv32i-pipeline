// -----------------------------------------------------------------------------
// rv_dmem.sv - data RAM, byte-enable synchronous write, combinational read
//
// Only the low address bits are decoded; by convention software places data
// at 0x0001_0000 (see README).
// -----------------------------------------------------------------------------
module rv_dmem #(
  parameter int WORDS = 4096
) (
  input  logic        clk,
  input  logic [31:0] addr,
  input  logic        we,
  input  logic [3:0]  be,
  input  logic [31:0] wdata,
  output logic [31:0] rdata
);

  localparam int AW = $clog2(WORDS);

  logic [31:0]   mem [WORDS];
  logic [AW-1:0] idx;

  assign idx = addr[AW+1:2];

  initial begin
    for (int i = 0; i < WORDS; i++) mem[i] = '0;
  end

  always_ff @(posedge clk) begin
    if (we) begin
      for (int b = 0; b < 4; b++)
        if (be[b]) mem[idx][8*b +: 8] <= wdata[8*b +: 8];
    end
  end

  assign rdata = mem[idx];

endmodule
