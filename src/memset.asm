; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; 内部实现（由 src/dispatch.c 运行期分派）：
;   _fm_memset_sse2 : SSE2，16 字节广播写
;   _fm_memset_avx2 : AVX2，32 字节广播写
;   fm_memset_scalar: 原逐字节实现，语义基准与兜底
; 说明见 docs/simd-optimization.md

global _fm_memset_sse2
global _fm_memset_avx2
global fm_memset_scalar

section .text
_fm_memset_sse2:
    mov     rax, rdi
    movd    xmm0, esi           ; 低字节 = c
    punpcklbw xmm0, xmm0        ; 字节 -> 2 字节一份
    punpcklwd xmm0, xmm0        ; 2 字节 -> 4 字节一份
    pshufd  xmm0, xmm0, 0       ; 广播到 16 字节
    test    rdx, rdx
    jz      .done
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

_fm_memset_avx2:
    mov     rax, rdi
    test    rdx, rdx
    jz      .done
    vmovd   xmm0, esi
    vpbroadcastb ymm0, xmm0     ; 广播到 32 字节
    mov     rcx, rdx
    shr     rcx, 5
    jz      .tail
.loop32:
    vmovdqu [rdi], ymm0
    add     rdi, 32
    dec     rcx
    jnz     .loop32
.tail:
    and     rdx, 31
    jz      .vzu
.tailb:
    mov     [rdi], sil
    inc     rdi
    dec     rdx
    jnz     .tailb
.vzu:
    vzeroupper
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
