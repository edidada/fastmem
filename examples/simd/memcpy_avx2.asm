; fastmem SIMD 示例：memcpy（AVX2，32 字节步进）
; 与 docs/simd-optimization.md 4.5 节说明一致

global fm_memcpy_avx2

section .text
fm_memcpy_avx2:
    mov     rax, rdi
    mov     rcx, rdx
    shr     rcx, 5
    jz      .tail
.loop32:
    vmovdqu ymm0, [rsi]
    vmovdqu [rdi], ymm0
    add     rsi, 32
    add     rdi, 32
    dec     rcx
    jnz     .loop32
.tail:
    and     rdx, 31
    jz      .vzu
.tailb:
    mov     cl, [rsi]
    mov     [rdi], cl
    inc     rsi
    inc     rdi
    dec     rdx
    jnz     .tailb
.vzu:
    vzeroupper
.done:
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
