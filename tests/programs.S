# Small real programs: Fibonacci table, recursive factorial using the stack,
# and bubble sort. Exercises calls, returns, loops, and memory together.
    .text
    li sp, 0x14000           # top of data RAM
    li s0, 0x10000

    # ---------------------------------------------------------------
    li gp, 1                 # fib[0..19] into memory, check fib[19] = 4181
    li t0, 0
    li t1, 1
    sw t0, 0(s0)
    sw t1, 4(s0)
    li t2, 2                 # i
    li t3, 20
fib_loop:
    slli t4, t2, 2
    add t4, t4, s0           # &fib[i]
    lw t5, -4(t4)
    lw t6, -8(t4)
    add t5, t5, t6
    sw t5, 0(t4)
    addi t2, t2, 1
    blt t2, t3, fib_loop
    lw t5, 76(s0)
    li t6, 4181
    bne t5, t6, fail

    # ---------------------------------------------------------------
    li gp, 2                 # factorial(10) = 3628800 (recursive, uses stack)
    li a0, 10
    call fact
    li t0, 3628800
    bne a0, t0, fail

    # ---------------------------------------------------------------
    li gp, 3                 # bubble sort 8 words at 0x10100
    addi s1, s0, 0x100
    li t0, 42
    sw t0, 0(s1)
    li t0, -7
    sw t0, 4(s1)
    li t0, 1000
    sw t0, 8(s1)
    li t0, 0
    sw t0, 12(s1)
    li t0, 13
    sw t0, 16(s1)
    li t0, -300
    sw t0, 20(s1)
    li t0, 5
    sw t0, 24(s1)
    li t0, 13
    sw t0, 28(s1)

    li t0, 7                 # outer passes
outer:
    mv t1, s1
    li t2, 7
inner:
    lw t3, 0(t1)
    lw t4, 4(t1)
    ble t3, t4, no_swap
    sw t4, 0(t1)
    sw t3, 4(t1)
no_swap:
    addi t1, t1, 4
    addi t2, t2, -1
    bnez t2, inner
    addi t0, t0, -1
    bnez t0, outer

    mv t1, s1                # verify ascending order
    li t2, 7
check:
    lw t3, 0(t1)
    lw t4, 4(t1)
    bgt t3, t4, fail
    addi t1, t1, 4
    addi t2, t2, -1
    bnez t2, check
    lw t3, 0(s1)
    li t4, -300
    bne t3, t4, fail
    lw t3, 28(s1)
    li t4, 1000
    bne t3, t4, fail

pass:
    li a0, 0
    ecall
fail:
    mv a0, gp
    ecall

# ---------------------------------------------------------------
# a0 = fact(a0), recursive, multiplication by repeated addition
fact:
    addi sp, sp, -8
    sw ra, 4(sp)
    sw a0, 0(sp)
    li t0, 2
    blt a0, t0, fact_base
    addi a0, a0, -1
    call fact                # a0 = fact(n-1)
    lw t1, 0(sp)             # n
    mv t2, a0
    li a0, 0
mul_loop:                    # a0 = t2 * t1
    add a0, a0, t2
    addi t1, t1, -1
    bnez t1, mul_loop
    j fact_ret
fact_base:
    li a0, 1
fact_ret:
    lw ra, 4(sp)
    addi sp, sp, 8
    ret
