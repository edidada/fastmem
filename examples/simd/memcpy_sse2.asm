; fastmem SIMD 示例：memcpy（SSE2，16 字节步进）
; 与 docs/simd-optimization.md 4.2 节一致

global fm_memcpy_sse2

section .text
fm_memcpy_sse2:
    mov     rax, rdi
    mov     rcx, rdx
    shr     rcx, 4
    jz      .tail
.loop16:
    movdqu  xmm0, [rsi]
    movdqu  [rdi], xmm0
    add     rsi, 16
    add     rdi, 16
    dec     rcx
    jnz     .loop16
.tail:
    and     rdx, 15
    jz      .done
.tailb:
    mov     cl, [rsi]
    mov     [rdi], cl
    inc     rsi
    inc     rdi
    dec     rdx
    jnz     .tailb
.done:
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
