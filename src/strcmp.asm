; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; 内部实现（由 src/dispatch.c 运行期分派）：
;   _fm_strcmp_sse2 : SSE2，16 字节比较
;   _fm_strcmp_avx2 : AVX2，32 字节比较
;   fm_strcmp_scalar: 原逐字节实现，语义基准与兜底
;
; 向量段先把第一个指针用标量推进到块对齐，之后块内只做"对齐读 + 非对齐读"。
; 关键顺序：先算 NUL 掩码，再在"首个 NUL 之前"找差异位。反过来先判全等会读
; 到串尾之后的字节（那部分不属于字符串，比较结果不可依赖）。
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
    pmovmskb r8d, xmm3          ; 相等掩码（低 16 位有效）
    pcmpeqb xmm1, xmm0
    pmovmskb ecx, xmm1          ; NUL 掩码
    test    ecx, ecx
    jnz     .has_zero
    cmp     r8d, 0xFFFF
    jne     .neq_all
    add     rdi, 16
    add     rsi, 16
    jmp     .loop
.neq_all:
    xor     r8d, 0xFFFF         ; 块内无 NUL，差异位就是首个不等字节
    bsf     eax, r8d
    jmp     .diff_at
.has_zero:
    bsf     edx, ecx            ; 首个 NUL 下标 z
    mov     eax, -1
    mov     ecx, edx
    shl     eax, cl
    not     eax                 ; (1 << z) - 1：只看 NUL 之前的字节
    xor     r8d, 0xFFFF
    and     eax, r8d
    jz      .equal              ; NUL 之前全相等 → 两串相等
    bsf     eax, eax
.diff_at:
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
.loop:                          ; 每轮 64 字节（2×32B），相等与 NUL 掩码各合并成 64 位
    vmovdqa ymm1, [rdi]
    vmovdqa ymm2, [rdi+32]
    vmovdqu ymm3, [rsi]
    vmovdqu ymm4, [rsi+32]
    vpcmpeqb ymm5, ymm1, ymm3
    vpcmpeqb ymm6, ymm2, ymm4
    vpmovmskb r8d, ymm5
    vpmovmskb r9d, ymm6
    shl     r9, 32
    or      r8, r9              ; 相等掩码
    vpcmpeqb ymm1, ymm1, ymm0
    vpcmpeqb ymm2, ymm2, ymm0
    vpmovmskb ecx, ymm1
    vpmovmskb edx, ymm2
    shl     rdx, 32
    or      rcx, rdx            ; NUL 掩码
    test    rcx, rcx
    jnz     .has_zero
    cmp     r8, -1
    jne     .neq_all
    add     rdi, 64
    add     rsi, 64
    jmp     .loop
.neq_all:
    not     r8
    bsf     r9, r8
    jmp     .diff_at
.has_zero:
    bsf     rdx, rcx            ; 首个 NUL 的下标 z
    mov     r9, -1
    mov     rcx, rdx
    shl     r9, cl
    not     r9                  ; (1 << z) - 1
    not     r8
    and     r9, r8
    jz      .equal
    bsf     r9, r9
.diff_at:
    movzx   edx, byte [rdi+r9]
    movzx   ecx, byte [rsi+r9]
    mov     eax, edx
    sub     eax, ecx
    vzeroupper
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
