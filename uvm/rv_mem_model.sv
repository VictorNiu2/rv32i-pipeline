// Word-organised memory. One instance backs each responder agent; the
// reference model shares the instruction image and keeps its own data copy.
// Only the low address bits are decoded, exactly like rtl/rv_dmem.sv.
class rv_mem_model extends uvm_object;

  `uvm_object_utils(rv_mem_model)

  protected bit [31:0] mem[];

  function new(string name = "rv_mem_model");
    super.new(name);
  endfunction

  function void configure(int unsigned words);
    mem = new[words];
    clear();
  endfunction

  function void clear();
    foreach (mem[i]) mem[i] = '0;
  endfunction

  function int unsigned words();
    return mem.size();
  endfunction

  function int unsigned index(bit [31:0] addr);
    return (addr >> 2) % mem.size();
  endfunction

  function bit [31:0] read(bit [31:0] addr);
    return mem[index(addr)];
  endfunction

  function void write(bit [31:0] addr, bit [31:0] data, bit [3:0] be);
    int unsigned i = index(addr);
    for (int b = 0; b < 4; b++)
      if (be[b]) mem[i][8*b +: 8] = data[8*b +: 8];
  endfunction

  function void load(bit [31:0] image[$]);
    if (image.size() > mem.size())
      `uvm_fatal("MEM", $sformatf("image of %0d words does not fit in %0d", image.size(), mem.size()))
    clear();
    foreach (image[i]) mem[i] = image[i];
  endfunction

  // Load a $readmemh-style file (one hex word per line, no @addresses).
  function bit load_hex(string path);
    int        fd;
    bit [31:0] w;
    bit [31:0] image[$];
    fd = $fopen(path, "r");
    if (fd == 0) return 0;
    while ($fscanf(fd, "%h", w) == 1) image.push_back(w);
    $fclose(fd);
    load(image);
    return 1;
  endfunction

endclass
