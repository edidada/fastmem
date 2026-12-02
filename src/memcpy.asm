; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; 内部实现（由 src/dispatch.c 运行期分派）：
;   _fm_memcpy_sse2 : SSE2，16 字节块 + 标量尾
;   _fm_memcpy_avx2 : AVX2，32 字节块 + 标量尾
;   fm_memcpy_scalar: 原逐字节实现，语义基准与兜底
; 说明见 docs/simd-optimization.md

global _fm_memcpy_sse2
global _fm_memcpy_avx2
global fm_memcpy_scalar

section .text
_fm_memcpy_sse2:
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

_fm_memcpy_avx2:
    mov     rax, rdi
    test    rdx, rdx
    jz      .done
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
