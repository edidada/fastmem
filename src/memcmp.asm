; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; 内部实现（由 src/dispatch.c 运行期分派）：
;   _fm_memcmp_sse2 : SSE2，16 字节比较，首个不等字节处返回差值
;   _fm_memcmp_avx2 : AVX2，32 字节比较
;   fm_memcmp_scalar: 原逐字节实现，语义基准与兜底
; 说明见 docs/simd-optimization.md

global _fm_memcmp_sse2
global _fm_memcmp_avx2
global fm_memcmp_scalar

section .text
_fm_memcmp_sse2:
    mov     rcx, rdx
    shr     rcx, 4
    jz      .tail
.loop16:
    movdqu  xmm0, [rdi]
    movdqu  xmm1, [rsi]
    pcmpeqb xmm0, xmm1
    pmovmskb r8d, xmm0
    cmp     r8d, 0xFFFF
    jne     .diff
    add     rdi, 16
    add     rsi, 16
    dec     rcx
    jnz     .loop16
.tail:
    and     rdx, 15
    jz      .equal
.tb:
    movzx   eax, byte [rdi]
    movzx   ecx, byte [rsi]
    cmp     eax, ecx
    jne     .sub
    inc     rdi
    inc     rsi
    dec     rdx
    jnz     .tb
.equal:
    xor     eax, eax
    ret
.sub:
    sub     eax, ecx
    ret
.diff:
    not     r8d
    or      r8d, 0xFFFF0000     ; 只保留低 16 位
    bsf     r8d, r8d
    movzx   eax, byte [rdi+r8]
    movzx   ecx, byte [rsi+r8]
    sub     eax, ecx
    ret

_fm_memcmp_avx2:
    mov     rcx, rdx
    shr     rcx, 5
    jz      .tail
.loop32:
    vmovdqu ymm0, [rdi]
    vmovdqu ymm1, [rsi]
    vpcmpeqb ymm0, ymm0, ymm1
    vpmovmskb r8d, ymm0
    cmp     r8d, -1
    jne     .diff
    add     rdi, 32
    add     rsi, 32
    dec     rcx
    jnz     .loop32
.tail:
    vzeroupper
    and     rdx, 31
    jz      .equal
.tb:
    movzx   eax, byte [rdi]
    movzx   ecx, byte [rsi]
    cmp     eax, ecx
    jne     .sub
    inc     rdi
    inc     rsi
    dec     rdx
    jnz     .tb
.equal:
    xor     eax, eax
    ret
.sub:
    sub     eax, ecx
    ret
.diff:
    vzeroupper
    not     r8d
    bsf     r8d, r8d
    movzx   eax, byte [rdi+r8]
    movzx   ecx, byte [rsi+r8]
    sub     eax, ecx
    ret

fm_memcmp_scalar:
    test    rdx, rdx
    jz      .seq
.sloop:
    movzx   eax, byte [rdi]
    movzx   ecx, byte [rsi]
    cmp     eax, ecx
    jne     .sdiff
    inc     rdi
    inc     rsi
    dec     rdx
    jnz     .sloop
.seq:
    xor     eax, eax
    ret
.sdiff:
    sub     eax, ecx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
