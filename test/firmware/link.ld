/* Mapa de memoria de femto_UN: el ENLAZADOR decide dónde va cada cosa (el compilador no sabe de memorias).
 *
 * Política (prioridad por construcción, no hay "spill" automático):
 *   código y constantes  -> FLASH
 *   variables globales   -> MINIRAM  (.data inicializado se copia desde la flash en crt0; .bss se pone a 0)
 *   pila                 -> STACKRAM (sólo ahí: sp = _stack_top, ver crt0.S)
 *   datos grandes        -> SPIRAM, SOLO si el programa lo pide: __attribute__((section(".spiram")))
 * Si .data+.bss no caben en la mini RAM el enlace FALLA ("region MINIRAM overflowed"): hay que mover a
 * mano lo grande a .spiram. La SPI RAM sólo admite lw/sw alineados (sin sb/sh), por eso nunca es el
 * destino por defecto.
 */
ENTRY(_start)
MEMORY {
    FLASH    (rx)  : ORIGIN = 0x00000000, LENGTH = 64K    /* 0x0000..0xFFFF (la SPI RAM oculta 0x10000+) */
    SPIRAM   (rw)  : ORIGIN = 0x00010000, LENGTH = 64K
    MINIRAM  (rw)  : ORIGIN = 0x00020000, LENGTH = 128    /* 32x32 OpenRAM */
    STACKRAM (rw)  : ORIGIN = 0x00030000, LENGTH = 128    /* 32x32 OpenRAM */
}
SECTIONS {
    .text : { KEEP(*(.init)) *(.text*) *(.rodata*) *(.srodata*) . = ALIGN(4); } > FLASH

    .data : ALIGN(4) {
        _data_start = .;
        *(.data*) *(.sdata*)
        . = ALIGN(4);
        _data_end = .;
    } > MINIRAM AT> FLASH
    _data_load = LOADADDR(.data);

    .bss (NOLOAD) : ALIGN(4) {
        _bss_start = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4);
        _bss_end = .;
    } > MINIRAM

    /* Datos grandes pedidos explícitamente; sin inicializar (se ponen a 0 a mano si hace falta) */
    .spiram (NOLOAD) : ALIGN(4) { *(.spiram*) } > SPIRAM

    .stack (NOLOAD) : ALIGN(16) { . = . + LENGTH(STACKRAM); } > STACKRAM
    _stack_top = ORIGIN(STACKRAM) + LENGTH(STACKRAM);

    /DISCARD/ : { *(.comment) *(.riscv.attributes) }
}
ASSERT(_stack_top == 0x30080, "la pila debe terminar en 0x30080 (RAM de pila del decodificador)")
ASSERT(SIZEOF(.text) + SIZEOF(.data) <= 64K, "imagen demasiado grande para la region FLASH visible (64K)")
