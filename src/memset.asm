; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; fm_memset          : SSE2 实现（16 字节广播写 + 标量尾）
; fm_memset_scalar   : 原逐字节实现，保留为语义基准与 SIMD 不可用时的兜底
; 说明见 docs/simd-optimization.md

global fm_memset
global fm_memset_scalar

section .text
fm_memset:
    mov     rax, rdi
    movd    xmm0, esi           ; 低字节 = c
    punpcklbw xmm0, xmm0        ; 字节 -> 2 字节一份
    punpcklwd xmm0, xmm0        ; 2 字节 -> 4 字节一份
    pshufd  xmm0, xmm0, 0       ; 广播到 16 字节
    mov     rcx, rdx
    shr     rcx, 4
    jz      .tail
.loop16:
    movdqu  [rdi], xmm0
    add     rdi, 16
    dec     rcx
    jnz     .loop16
.tail:
    and     rdx, 15
    jz      .done
.tailb:
    mov     [rdi], sil
    inc     rdi
    dec     rdx
    jnz     .tailb
.done:
    ret

fm_memset_scalar:
    mov     rax, rdi
    mov     cl, sil
.sloop:
    test    rdx, rdx
    jz      .sdone
    mov     [rdi], cl
    inc     rdi
    dec     rdx
    jmp     .sloop
.sdone:
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
