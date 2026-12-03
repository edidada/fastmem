; A/B 对照：64 字节展开的"两个 pmovmskb 合并成 64 位掩码"版本
; （src/memchr.asm 在 cef026d 处的实现，已被"vpor + vptest 单次判定"取代）
; 只编进 bench 可执行文件，不进静态库，符号带 _ab_ 前缀。

global _ab_memchr_avx2_64mk

section .text
_ab_memchr_avx2_64mk:
    test    rdx, rdx
    jz      .nf
    mov     rax, rdi
    vmovd   xmm0, esi
    vpbroadcastb ymm0, xmm0
.loop64:
    cmp     rdx, 64
    jb      .loop32
    vmovdqu ymm1, [rax]
    vmovdqu ymm2, [rax+32]
    vpcmpeqb ymm1, ymm1, ymm0
    vpcmpeqb ymm2, ymm2, ymm0
    vpmovmskb ecx, ymm1
    vpmovmskb r8d, ymm2
    shl     r8, 32
    or      rcx, r8
    test    rcx, rcx
    jnz     .hit64
    add     rax, 64
    sub     rdx, 64
    jmp     .loop64
.hit64:
    bsf     rcx, rcx
    add     rax, rcx
    vzeroupper
    ret
.loop32:
    cmp     rdx, 32
    jb      .tail
    vmovdqu ymm1, [rax]
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1
    test    ecx, ecx
    jnz     .hit32
    add     rax, 32
    sub     rdx, 32
    jmp     .loop32
.hit32:
    bsf     ecx, ecx
    add     rax, rcx
    vzeroupper
    ret
.tail:
    vzeroupper
    test    rdx, rdx
    jz      .nf
.tb:
    cmp     byte [rax], sil
    je      .done
    inc     rax
    dec     rdx
    jnz     .tb
.nf:
    xor     eax, eax
.done:
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
