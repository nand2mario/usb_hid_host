/* crt0.S : Ultra-minimal RV32I/RV32IC startup for usb_hid_host2 */
.section .text.start, "ax"
.global _start
_start:
    la sp, _stack_top

    /* Zero .bss */
    la t0, _bss_start
    la t1, _bss_end
1:
    bgeu t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:
    call main
3:
    j 3b
