# Byte / halfword / word loads and stores, byte lanes and sign extension.
    .text
    li s0, 0x10000

    li gp, 1                 # word store / load
    li t0, 0x89abcdef
    sw t0, 0(s0)
    lw t1, 0(s0)
    bne t1, t0, fail

    li gp, 2                 # byte loads from each lane, signed and unsigned
    lb t1, 0(s0)
    li t3, 0xffffffef
    bne t1, t3, fail
    lbu t1, 1(s0)
    li t3, 0xcd
    bne t1, t3, fail
    lb t1, 2(s0)
    li t3, 0xffffffab
    bne t1, t3, fail
    lbu t1, 3(s0)
    li t3, 0x89
    bne t1, t3, fail

    li gp, 3                 # halfword loads from both lanes
    lh t1, 0(s0)
    li t3, 0xffffcdef
    bne t1, t3, fail
    lhu t1, 2(s0)
    li t3, 0x89ab
    bne t1, t3, fail
    lh t1, 2(s0)
    li t3, 0xffff89ab
    bne t1, t3, fail

    li gp, 4                 # byte stores only touch their lane
    li t0, 0x11223344
    sw t0, 4(s0)
    li t1, 0xaa
    sb t1, 5(s0)
    lw t2, 4(s0)
    li t3, 0x1122aa44
    bne t2, t3, fail
    sb t1, 7(s0)
    lw t2, 4(s0)
    li t3, 0xaa22aa44
    bne t2, t3, fail

    li gp, 5                 # halfword stores only touch their lane
    li t1, 0xbeef
    sh t1, 6(s0)
    lw t2, 4(s0)
    li t3, 0xbeefaa44
    bne t2, t3, fail
    li t1, 0x12345678        # upper bits of the source are ignored
    sh t1, 4(s0)
    lw t2, 4(s0)
    li t3, 0xbeef5678
    bne t2, t3, fail

    li gp, 6                 # negative offsets
    addi s1, s0, 64
    li t0, 0x600d
    sw t0, -4(s1)
    lw t1, 60(s0)
    bne t1, t0, fail

    li gp, 7                 # store then immediate reload of the same address
    li t0, 0x0a0b0c0d
    sw t0, 8(s0)
    lbu t1, 8(s0)
    li t3, 0x0d
    bne t1, t3, fail

pass:
    li a0, 0
    ecall
fail:
    mv a0, gp
    ecall
