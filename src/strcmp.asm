; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; 内部实现（由 src/dispatch.c 运行期分派）：
;   _fm_strcmp_sse2 : SSE2，16 字节比较；先把第一个指针标量推进到 16B 对齐，
;                     向量段做一次对齐读 + 一次非对齐读，NUL 与不等判定同一轮出结果
;   _fm_strcmp_avx2 : AVX2，32 字节版本
;   fm_strcmp_scalar: 原逐字节实现，语义基准与兜底
; 说明见 docs/simd-optimization.md

global _fm_strcmp_sse2
global _fm_strcmp_avx2
global fm_strcmp_scalar

section .text
_fm_strcmp_sse2:
    test    rdi, 15
    jz      .vec
.prologue:
    movzx   eax, byte [rdi]
    movzx   edx, byte [rsi]
    cmp     eax, edx
    jne     .sub
    test    eax, eax
    jz      .equal
    inc     rdi
    inc     rsi
    test    rdi, 15
    jnz     .prologue
.vec:
    pxor    xmm0, xmm0
.loop:
    movdqa  xmm1, [rdi]
    movdqu  xmm2, [rsi]
    movdqa  xmm3, xmm1
    pcmpeqb xmm3, xmm2
    pmovmskb eax, xmm3
    cmp     eax, 0xFFFF
    jne     .neq
    pcmpeqb xmm1, xmm0          ; 本块内是否出现 NUL
    pmovmskb ecx, xmm1
    test    ecx, ecx
    jnz     .equal              ; 全块相等且遇到串尾 → 相等
    add     rdi, 16
    add     rsi, 16
    jmp     .loop
.neq:
    not     eax
    or      eax, 0xFFFF0000
    bsf     eax, eax
    movzx   edx, byte [rdi+rax]
    movzx   ecx, byte [rsi+rax]
    mov     eax, edx
    sub     eax, ecx
    ret
.sub:
    sub     eax, edx
    ret
.equal:
    xor     eax, eax
    ret

_fm_strcmp_avx2:
    test    rdi, 31
    jz      .vec
.prologue:
    movzx   eax, byte [rdi]
    movzx   edx, byte [rsi]
    cmp     eax, edx
    jne     .sub
    test    eax, eax
    jz      .equal
    inc     rdi
    inc     rsi
    test    rdi, 31
    jnz     .prologue
.vec:
    vpxor   ymm0, ymm0, ymm0
.loop:
    vmovdqa ymm1, [rdi]
    vmovdqu ymm2, [rsi]
    vpcmpeqb ymm3, ymm1, ymm2
    vpmovmskb eax, ymm3
    cmp     eax, -1
    jne     .neq
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1
    test    ecx, ecx
    jnz     .equal
    add     rdi, 32
    add     rsi, 32
    jmp     .loop
.neq:
    vzeroupper
    not     eax
    bsf     eax, eax
    movzx   edx, byte [rdi+rax]
    movzx   ecx, byte [rsi+rax]
    mov     eax, edx
    sub     eax, ecx
    ret
.sub:
    sub     eax, edx
    ret
.equal:
    vzeroupper
    xor     eax, eax
    ret

fm_strcmp_scalar:
.sloop:
    movzx   eax, byte [rdi]
    movzx   edx, byte [rsi]
    cmp     eax, edx
    jne     .sub
    test    eax, eax
    jz      .equal
    inc     rdi
    inc     rsi
    jmp     .sloop
.sub:
    sub     eax, edx
    ret
.equal:
    xor     eax, eax
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
