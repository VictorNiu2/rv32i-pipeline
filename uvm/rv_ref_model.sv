// What the scoreboard needs from a reference model it runs in lock-step with
// the DUT. Implementations: rv_iss (SystemVerilog, always available) and
// rv_spike_ref (Spike over DPI-C, when the build includes Spike).
//
// step() executes the next instruction and returns the retirement the DUT
// must produce. acc_* then describe the data-bus access that instruction must
// make, in rv_core's bus encoding (byte enables, data replicated across lanes).
virtual class rv_ref_model extends uvm_object;

  bit          halted;   // reached ECALL/EBREAK (or stopped on an error)
  string       error;    // set by step() when the program broke the model

  rv_mem_model imem;     // program image, shared with the instruction responder

  bit          acc_valid;
  bit          acc_we;
  bit [31:0]   acc_addr;
  bit [3:0]    acc_be;
  bit [31:0]   acc_wdata;

  function new(string name);
    super.new(name);
  endfunction

  pure virtual function rv_commit_item step();
  pure virtual function bit [31:0] get_reg(int unsigned r);
  pure virtual function string tag();   // short name used in report IDs

  virtual function void finish();
  endfunction

  protected function void set_load_access(bit [31:0] addr);
    acc_valid = 1'b1;
    acc_we    = 1'b0;
    acc_addr  = addr;
  endfunction

  protected function void set_store_access(bit [31:0] addr, int unsigned size, bit [31:0] data);
    case (size)
      1:       begin acc_be = 4'b0001 << addr[1:0]; acc_wdata = {4{data[7:0]}};  end
      2:       begin acc_be = 4'b0011 << addr[1:0]; acc_wdata = {2{data[15:0]}}; end
      default: begin acc_be = 4'b1111;              acc_wdata = data;            end
    endcase
    acc_valid = 1'b1;
    acc_we    = 1'b1;
    acc_addr  = addr;
  endfunction

endclass
