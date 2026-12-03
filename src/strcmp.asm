; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; 内部实现（由 src/dispatch.c 运行期分派）：
;   _fm_strcmp_sse2 : SSE2，16 字节比较
;   _fm_strcmp_avx2 : AVX2，32 字节比较
;   fm_strcmp_scalar: 原逐字节实现，语义基准与兜底
;
; 向量段先把第一个指针用标量推进到块对齐，之后块内只做"对齐读 + 非对齐读"。
; 关键顺序：先算 NUL 掩码，再在"到首个 NUL（含该字节）为止"的范围内找差异位。
; 反过来先判全等会读到串尾之后的字节（那部分不属于字符串，比较结果不可依赖）；
; 只看到 NUL 之前又会漏掉"一个串在该位结束、另一个串还有字节"的情况。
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
    mov     eax, 2
    mov     ecx, edx
    shl     eax, cl
    dec     eax                 ; (2 << z) - 1：含 NUL 所在字节
    xor     r8d, 0xFFFF
    and     eax, r8d
    jz      .equal              ; 到 NUL（含）为止全相等 → 两串相等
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
.loop:                          ; 每轮 64 字节，"是否存在停止字节"只判一次
    vmovdqa ymm1, [rdi]
    vmovdqu ymm3, [rsi]
    vpxor   ymm5, ymm1, ymm3
    vpminub ymm5, ymm5, ymm1    ; min(a^b, a)：a==b 或 a==0 的字节变 0
    vmovdqa ymm2, [rdi+32]
    vmovdqu ymm4, [rsi+32]
    vpxor   ymm6, ymm2, ymm4
    vpminub ymm6, ymm6, ymm2
    vpminub ymm5, ymm5, ymm6    ; 两块合一份：任一块停止即留 0 字节
    vpcmpeqb ymm5, ymm5, ymm0
    vpmovmskb ecx, ymm5
    test    ecx, ecx
    jnz     .stop
    add     rdi, 64
    add     rsi, 64
    jmp     .loop
.stop:                          ; 停止点只出现一次，这里按 32B 精确重算掩码
    vmovdqa ymm1, [rdi]
    vmovdqu ymm3, [rsi]
    vpcmpeqb ymm5, ymm1, ymm3
    vpmovmskb r8d, ymm5         ; 相等掩码
    vpcmpeqb ymm6, ymm1, ymm0
    vpmovmskb ecx, ymm6         ; NUL 掩码（只看第一个指针）
    test    ecx, ecx
    jnz     .has_zero
    cmp     r8d, -1
    jne     .neq32
    add     rdi, 32
    add     rsi, 32
    jmp     .stop               ; 前 32B 干净，重算后 32B
.has_zero:
    bsf     edx, ecx            ; 首个 NUL 的下标 z
    mov     eax, 2
    mov     ecx, edx
    shl     eax, cl
    dec     eax                 ; (2 << z) - 1：含 NUL 所在字节
    not     r8d
    and     eax, r8d
    jz      .equal              ; 到 NUL（含）为止全相等 → 两串相等
    bsf     eax, eax
    jmp     .diff_at
.neq32:
    not     r8d
    bsf     eax, r8d
.diff_at:
    movzx   edx, byte [rdi+rax]
    movzx   ecx, byte [rsi+rax]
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
