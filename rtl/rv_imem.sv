// -----------------------------------------------------------------------------
// rv_imem.sv - instruction ROM, word addressed, combinational read
// -----------------------------------------------------------------------------
module rv_imem #(
  parameter int    WORDS     = 4096,
  parameter        INIT_FILE = ""
) (
  input  logic [31:0] addr,
  output logic [31:0] rdata
);

  localparam int AW = $clog2(WORDS);

  logic [31:0] mem [WORDS];

  initial begin
    if (INIT_FILE != "") $readmemh(INIT_FILE, mem);
  end

  assign rdata = mem[addr[AW+1:2]];

endmodule
