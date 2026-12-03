; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; 内部实现（由 src/dispatch.c 运行期分派，符号以下划线开头，不对外暴露）：
;   _fm_strlen_sse2 : SSE2，16 字节步进（x86-64 基线指令集）
;   _fm_strlen_avx2 : AVX2，32 字节步进
;   fm_strlen_scalar: 原逐字节实现，语义基准与兜底
; 说明见 docs/simd-optimization.md

global _fm_strlen_sse2
global _fm_strlen_avx2
global fm_strlen_scalar

section .text
_fm_strlen_sse2:
    mov     rax, rdi
    test    rdi, 15
    jz      .vec
.prologue:                      ; 标量推进到 16B 对齐，最多 15 字节
    cmp     byte [rax], 0
    je      .done
    inc     rax
    test    rax, 15
    jnz     .prologue
.vec:
    pxor    xmm0, xmm0
.loop:
    movdqa  xmm1, [rax]         ; 对齐读，永不跨页
    pcmpeqb xmm1, xmm0
    pmovmskb ecx, xmm1
    test    ecx, ecx
    jnz     .tail
    add     rax, 16
    jmp     .loop
.tail:
    bsf     ecx, ecx
    add     rax, rcx
.done:
    sub     rax, rdi
    ret

_fm_strlen_avx2:
    mov     rax, rdi
    test    rdi, 31
    jz      .vec
.prologue:                      ; 标量推进到 32B 对齐
    cmp     byte [rax], 0
    je      .done
    inc     rax
    test    rax, 31
    jnz     .prologue
.vec:
    vpxor   ymm0, ymm0, ymm0
.loop:                          ; 每轮 64 字节，"是否含 0 字节"只判一次
    vmovdqa ymm1, [rax]         ; 对齐读，永不跨页
    vmovdqa ymm2, [rax+32]
    vpminub ymm1, ymm1, ymm2    ; 两块按字节取 min：任一块为 0，结果即为 0
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1
    test    ecx, ecx
    jnz     .hit
    add     rax, 64
    jmp     .loop
.hit:                           ; 命中只出现一次，这里按 32B 精确定位
    vmovdqa ymm1, [rax]
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1
    test    ecx, ecx
    jnz     .tail
    add     rax, 32
    vmovdqa ymm1, [rax]
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1         ; 前 32B 无 0，则 0 必在这一块
    bsf     ecx, ecx
    add     rax, rcx
    vzeroupper
    jmp     .done
.tail:
    bsf     ecx, ecx
    add     rax, rcx
    vzeroupper
.done:
    sub     rax, rdi
    ret

fm_strlen_scalar:
    xor     rcx, rcx
.sloop:
    cmp     byte [rdi+rcx], 0
    je      .sdone
    inc     rcx
    jmp     .sloop
.sdone:
    mov     rax, rcx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
