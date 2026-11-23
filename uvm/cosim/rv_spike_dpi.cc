// DPI-C bridge that runs Spike (riscv-isa-sim) as a lock-step reference model.
//
// The testbench copies the program into Spike's memory, then calls
// rv_spike_step() once per instruction the DUT retires. Each call executes
// exactly one instruction on Spike and reports what it did (PC, encoding,
// register write, memory access), taken from Spike's own commit log.
//
// Memory map matches rv_soc: 16 KiB at 0x0 (code) and 16 KiB at 0x0001_0000
// (data). Any other address faults inside Spike, which is reported as a trap.
//
// Built only when the Makefile finds Spike (SPIKE_HOME); see uvm/rv_spike_ref.sv.

#include <riscv/cfg.h>
#include <riscv/processor.h>
#include <riscv/simif.h>

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <exception>
#include <iostream>
#include <map>
#include <memory>
#include <string>
#include <vector>

namespace {

constexpr reg_t IMEM_BASE = 0x00000000, IMEM_SIZE = 0x4000;
constexpr reg_t DMEM_BASE = 0x00010000, DMEM_SIZE = 0x4000;

constexpr uint32_t INSN_ECALL  = 0x00000073;
constexpr uint32_t INSN_EBREAK = 0x00100073;

// Spike's view of the system: two RAM regions and nothing else.
class rv_spike_sim : public simif_t {
 public:
  rv_spike_sim() : imem_(IMEM_SIZE, 0), dmem_(DMEM_SIZE, 0) {
    cfg_.isa        = "rv32i";
    cfg_.priv       = "M";
    cfg_.pmpregions = 0;
  }

  char* addr_to_mem(reg_t paddr) override {
    if (paddr >= IMEM_BASE && paddr < IMEM_BASE + IMEM_SIZE) return &imem_[paddr - IMEM_BASE];
    if (paddr >= DMEM_BASE && paddr < DMEM_BASE + DMEM_SIZE) return &dmem_[paddr - DMEM_BASE];
    return nullptr;
  }
  bool mmio_load(reg_t, size_t, uint8_t*) override { return false; }   // -> access fault
  bool mmio_store(reg_t, size_t, const uint8_t*) override { return false; }
  void proc_reset(unsigned) override {}
  const cfg_t& get_cfg() const override { return cfg_; }
  const std::map<size_t, processor_t*>& get_harts() const override { return harts_; }
  const char* get_symbol(uint64_t) override { return nullptr; }

  cfg_t& cfg() { return cfg_; }
  void add_hart(processor_t* p) { harts_[0] = p; }

 private:
  cfg_t                          cfg_;
  std::map<size_t, processor_t*> harts_;
  std::vector<char>              imem_;
  std::vector<char>              dmem_;
};

std::unique_ptr<rv_spike_sim> g_sim;
std::unique_ptr<processor_t>  g_proc;
FILE*                         g_log = nullptr;
std::string                   g_error;

}  // namespace

extern "C" {

// Create a fresh Spike hart (RV32I, M-mode only, PC = 0).
// log_path: "" discards Spike's commit log, anything else is a file to write it to.
int rv_spike_init(const char* log_path) {
  try {
    g_proc.reset();
    if (g_log) fclose(g_log);
    g_log = fopen((log_path && *log_path) ? log_path : "/dev/null", "w");
    if (!g_log) {
      g_error = std::string("cannot open Spike log file ") + log_path;
      return -1;
    }
    g_sim  = std::make_unique<rv_spike_sim>();
    g_proc = std::make_unique<processor_t>(g_sim->cfg().isa, g_sim->cfg().priv, &g_sim->cfg(),
                                           g_sim.get(), 0, false, g_log, std::cerr);
    g_sim->add_hart(g_proc.get());
    g_proc->enable_log_commits();   // fills state.log_reg_write / log_mem_* per step
    g_proc->get_state()->pc = IMEM_BASE;
    return 0;
  } catch (const std::exception& e) {
    g_error = std::string("Spike init failed: ") + e.what();
    return -1;
  }
}

// Backdoor-write one word of the program image.
void rv_spike_write_word(int addr, int data) {
  char* p = g_sim ? g_sim->addr_to_mem(static_cast<uint32_t>(addr)) : nullptr;
  if (p) std::memcpy(p, &data, 4);
}

// Execute one instruction.
//   returns 0 retired, 1 halt (ECALL/EBREAK, not executed), 2 trap / error
//   mem_kind: 0 none, 1 load, 2 store
int rv_spike_step(int* pc, int* insn, int* rd, int* rd_data, int* mem_kind, int* mem_addr,
                  int* mem_data, int* mem_size) {
  *rd = 0; *rd_data = 0; *mem_kind = 0; *mem_addr = 0; *mem_data = 0; *mem_size = 0;
  if (!g_proc) {
    g_error = "rv_spike_step called before rv_spike_init";
    return 2;
  }

  state_t* s       = g_proc->get_state();
  reg_t    cur_pc  = s->pc;
  char*    fetch_p = g_sim->addr_to_mem(cur_pc);
  uint32_t bits    = 0;
  *pc = static_cast<int>(cur_pc);
  if (!fetch_p) {
    g_error = "Spike: fetch outside memory at pc " + std::to_string(cur_pc);
    return 2;
  }
  std::memcpy(&bits, fetch_p, 4);
  *insn = static_cast<int>(bits);

  // The DUT halts on ECALL/EBREAK; in Spike they would trap to mtvec.
  if (bits == INSN_ECALL || bits == INSN_EBREAK) return 1;

  try {
    reg_t retired_before = s->minstret->read();
    g_proc->step(1);
    if (s->minstret->read() == retired_before) {
      char msg[128];
      std::snprintf(msg, sizeof msg, "Spike took a trap (mcause %llu) at pc %08llx",
                    (unsigned long long)s->mcause->read(), (unsigned long long)cur_pc);
      g_error = msg;
      return 2;
    }
  } catch (const std::exception& e) {
    g_error = std::string("Spike exception: ") + e.what();
    return 2;
  }

  // Integer register write (key = reg << 4 | type, type 0 = XPR); x0 is never reported
  for (const auto& w : s->log_reg_write) {
    int reg = static_cast<int>(w.first >> 4);
    if ((w.first & 0xf) == 0 && reg != 0) {
      *rd      = reg;
      *rd_data = static_cast<int>(static_cast<uint32_t>(w.second.v[0]));
      break;
    }
  }
  // Memory access: (address, value, size in bytes)
  if (!s->log_mem_write.empty()) {
    const auto& m = s->log_mem_write.front();
    *mem_kind = 2;
    *mem_addr = static_cast<int>(std::get<0>(m));
    *mem_data = static_cast<int>(std::get<1>(m));
    *mem_size = std::get<2>(m);
  } else if (!s->log_mem_read.empty()) {
    const auto& m = s->log_mem_read.front();
    *mem_kind = 1;
    *mem_addr = static_cast<int>(std::get<0>(m));
    *mem_size = std::get<2>(m);
  }
  return 0;
}

int rv_spike_get_reg(int reg) {
  return g_proc ? static_cast<int>(static_cast<uint32_t>(g_proc->get_state()->XPR[reg])) : 0;
}

const char* rv_spike_error() { return g_error.c_str(); }

void rv_spike_finish() {
  g_proc.reset();
  g_sim.reset();
  if (g_log) {
    fclose(g_log);
    g_log = nullptr;
  }
}

}  // extern "C"
