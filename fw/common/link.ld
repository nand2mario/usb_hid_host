/* link.ld : Unified 8-bit BRAM linker script (size set via --defsym=__bram_size=...) */
ENTRY(_start)

PROVIDE(__bram_size = 8192);

SECTIONS
{
    . = 0x00000000;

    .text : {
        KEEP(*(.text.start))
        *(.text .text.*)
        *(.rodata .rodata.*)
        . = ALIGN(4);
    }

    .data : {
        *(.sdata .sdata.*)
        *(.data .data.*)
        . = ALIGN(4);
    }

    .bss (NOLOAD) : {
        _bss_start = .;
        *(.sbss .sbss.*)
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(4);
        _bss_end = .;
    }

    _stack_top = __bram_size;
    ASSERT(_bss_end + 512 <= _stack_top, "Firmware + BSS exceeds BRAM size (need >=512B stack)")
}
