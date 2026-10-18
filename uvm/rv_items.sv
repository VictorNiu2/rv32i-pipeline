// Transactions observed at the core's ports.

// An instruction retired by the DUT, or the one the reference model predicts.
class rv_commit_item extends uvm_sequence_item;

  `uvm_object_utils(rv_commit_item)

  bit [31:0]   pc;
  bit [31:0]   instr;
  bit          rd_we;      // register write to rd != x0
  bit [4:0]    rd;
  bit [31:0]   rd_data;
  bit          mem_we;     // store
  bit [31:0]   mem_addr;   // load or store address
  bit [31:0]   mem_data;   // store data, masked to mem_size
  int unsigned mem_size;

  function new(string name = "rv_commit_item");
    super.new(name);
  endfunction

  virtual function string convert2string();
    string s = $sformatf("pc=%08h %08h %-24s", pc, instr, rv_disasm(instr));
    if (rd_we)  s = {s, $sformatf(" x%0d=%08h", rd, rd_data)};
    if (mem_we) s = {s, $sformatf(" mem[%08h]=%0h (%0dB)", mem_addr, mem_data, mem_size)};
    return s;
  endfunction

endclass


// One data-memory bus access (load or store) as seen on the dmem port.
class rv_dmem_item extends uvm_sequence_item;

  `uvm_object_utils(rv_dmem_item)

  bit        we;
  bit [31:0] addr;
  bit [3:0]  be;
  bit [31:0] wdata;
  bit [31:0] rdata;

  function new(string name = "rv_dmem_item");
    super.new(name);
  endfunction

  virtual function string convert2string();
    if (we) return $sformatf("WR addr=%08h be=%b wdata=%08h", addr, be, wdata);
    return $sformatf("RD addr=%08h rdata=%08h", addr, rdata);
  endfunction

endclass


// Per-cycle snapshot of pipeline control (coverage only).
class rv_pipe_item extends uvm_sequence_item;

  `uvm_object_utils(rv_pipe_item)

  bit        id_valid;
  bit [31:0] id_instr;
  bit        ex_valid;
  bit [31:0] ex_instr;
  bit        mem_valid;
  bit [31:0] mem_instr;
  bit        load_use;
  bit        redirect;
  bit [1:0]  fwd_a;
  bit [1:0]  fwd_b;
  bit        rf_we;
  bit [4:0]  rf_waddr;

  function new(string name = "rv_pipe_item");
    super.new(name);
  endfunction

endclass
