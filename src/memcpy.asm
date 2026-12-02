; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; fm_memcpy          : SSE2 实现（16 字节块 + 标量尾）
; fm_memcpy_scalar   : 原逐字节实现，保留为语义基准与 SIMD 不可用时的兜底
; 说明见 docs/simd-optimization.md

global fm_memcpy
global fm_memcpy_scalar

section .text
fm_memcpy:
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

fm_memcpy_scalar:
    mov     rax, rdi
    test    rdx, rdx
    jz      .sdone
.sloop:
    mov     cl, [rsi]
    mov     [rdi], cl
    inc     rsi
    inc     rdi
    dec     rdx
    jnz     .sloop
.sdone:
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
