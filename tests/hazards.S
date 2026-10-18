# Pipeline hazard tests: every forwarding path, load-use stalls, and the
# write-through register file. Each check reads a value produced 1, 2 or 3
# instructions earlier, so a missing path produces a stale value.
    .text
    li s0, 0x10000

    li gp, 1                 # EX/MEM -> EX (distance 1), both operands
    li t0, 10
    addi t1, t0, 5           # t1 = 15 (rs1 from EX/MEM)
    add t2, t1, t1           # t2 = 30 (rs1 and rs2 from EX/MEM)
    li t3, 30
    bne t2, t3, fail

    li gp, 2                 # MEM/WB -> EX (distance 2)
    li t0, 7
    nop
    addi t1, t0, 1
    li t3, 8
    bne t1, t3, fail

    li gp, 3                 # regfile write-through (distance 3)
    li t0, 9
    nop
    nop
    addi t1, t0, 1
    li t3, 10
    bne t1, t3, fail

    li gp, 4                 # newest producer wins when both stages match
    li t0, 1
    li t0, 2
    li t0, 3
    addi t1, t0, 0
    li t3, 3
    bne t1, t3, fail

    li gp, 5                 # load-use: dependent ALU op right after a load
    li t0, 0x1234
    sw t0, 0(s0)
    lw t1, 0(s0)
    addi t2, t1, 1           # needs 1-cycle stall then MEM/WB forward
    li t3, 0x1235
    bne t2, t3, fail

    li gp, 6                 # load-use into a branch comparison
    li t0, 77
    sw t0, 4(s0)
    lw t1, 4(s0)
    bne t1, t0, fail

    li gp, 7                 # load -> store data (rs2) and load -> store address (rs1)
    li t0, 0x10008
    sw t0, 8(s0)
    lw t1, 8(s0)             # t1 = 0x10008 (an address)
    sw t1, 4(t1)             # base from load: stores to 0x1000c
    lw t2, 12(s0)
    bne t2, t0, fail

    li gp, 8                 # store data forwarded from EX/MEM
    li t0, 0x55
    addi t1, t0, 1           # t1 = 0x56
    sw t1, 16(s0)
    lw t2, 16(s0)
    li t3, 0x56
    bne t2, t3, fail

    li gp, 9                 # load followed by load using it as base (pointer chase)
    li t0, 0x10020
    sw t0, 20(s0)
    li t1, 0xcafe
    sw t1, 32(s0)
    lw t2, 20(s0)            # t2 = 0x10020
    lw t3, 0(t2)             # t3 = 0xcafe
    bne t3, t1, fail

    li gp, 10                # load to x0 must not stall-forward garbage
    lw x0, 0(s0)
    addi t1, x0, 4
    li t3, 4
    bne t1, t3, fail

    li gp, 11                # JAL link value forwarded at distance 1
    jal t0, l11
l11:
    auipc t1, 0              # t1 = l11
    bne t0, t1, fail

    li gp, 12                # long dependency chain
    li t0, 1
    add t0, t0, t0
    add t0, t0, t0
    add t0, t0, t0
    add t0, t0, t0
    add t0, t0, t0           # 32
    lw t1, 0(s0)             # 0x1234 from test 5
    add t0, t0, t1           # load-use
    add t0, t0, t0
    li t3, 0x24a8            # (32 + 0x1234) * 2
    bne t0, t3, fail

pass:
    li a0, 0
    ecall
fail:
    mv a0, gp
    ecall
