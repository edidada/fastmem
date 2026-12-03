# fastmem 接入 SIMD：从逐字节标量到 SSE2 / AVX2

本文说明如何在不破坏现有 C 接口的前提下，把 `src/` 里的标量汇编写成向量化版本，并给出可以直接汇编运行的示例（`examples/simd/`，由 `cmake-ci` 在 GitHub Actions 上汇编、链接并跑对比测试）。

---

## 1. 现状：为什么慢，慢在哪

现有 100 个函数全部是"一个字节一条指令"的标量循环，例如 `fm_memcpy`：

```nasm
.loop:
    mov cl, [rsi]
    mov [rdi], cl
    inc rsi
    inc rdi
    dec rdx
    jnz .loop
```

每个字节要做 2 次访存 + 4 条循环控制指令，IPC 上限再高也只能跑到每周期 1～2 字节。glibc 的同名函数是 16/32/64 字节一条指令，差距主要来自这里，不是"汇编 vs C"。

热点排序（按真实负载的调用占比）：

| 优先级 | 函数 | 说明 |
| --- | --- | --- |
| P0 | `fm_memcpy` / `fm_memmove` / `fm_memset` / `fm_bzero` | 大块搬运，收益最大 |
| P0 | `fm_strlen` / `fm_strnlen` | 每次字符串操作都先调用 |
| P1 | `fm_memcmp` / `fm_strcmp` / `fm_memchr` / `fm_strchr` | 可一次比较/查找 16～32 字节 |
| P2 | `fm_strspn` / `fm_strcspn` / `fm_memcount` | 可用 `pcmpeqb` + 位掩码批处理 |
| P3 | `fm_memhash64` / `fm_memsum` / `fm_memavg` | 需要横向求和，收益中等 |

标量版本不要删除：它同时是**语义基准**和**不支持 SIMD 时的兜底**。

---

## 2. 选哪套指令集

| 指令集 | 每条指令字节数 | x86-64 可用性 | 检测要求 |
| --- | --- | --- | --- |
| SSE2 | 16 | 架构基线，任何 x86-64 CPU 必有 | 不需要检测，可做默认实现 |
| AVX2 | 32 | 2013 年后主流 | 必须检测 CPUID + OS 的 YMM 状态（OSXSAVE + XGETBV） |
| AVX-512（BW/VL） | 64 | 服务器/部分客户端 | 检测 + 注意降频 |
| `rep movsb`（ERMSB/FSRM） | 不定 | 大部分 CPU | 只在**大块**（>256B～1KB）且行为可预测时优于手写循环 |

结论：**默认实现用 SSE2**（零检测成本、绝对可用），**AVX2 作为可选的第二档**，用运行时分派选择。

---

## 3. 三个通用技巧

1. **先对齐，再向量化**
   用 `test rax, 15` 判断是否 16 字节对齐，未对齐时先用标量推进到边界（最多 15 次），之后用 `movdqa` 做对齐访问。
   对齐的意义不只是快：**16/32 字节对齐的访问永远不会跨 4KB 页**，所以 `strlen` 这类"可能读到字符串结尾之后"的函数才安全。

2. **尾部用标量收尾**
   块数 `n >> 4`，余数 `n & 15` 用标量循环，避免写越界，也避免为不足一个向量长度的数据启动 SIMD。

3. **小尺寸直接走标量**
   小于 1～2 个向量宽度（16/32 字节）时，向量化的准备开销大于收益，直接跳标量循环。

---

## 4. 四个典型函数的改法

> 下列代码与 `examples/simd/` 中的文件一致（`-f elf64`、SysV AMD64 调用约定，参数 `rdi/rsi/rdx`，返回值 `rax`）。

### 4.1 strlen：`pcmpeqb` + `pmovmskb` + `bsf`

一次比较 16 字节，用位掩码判断哪一字节是 0：

```nasm
global fm_strlen_sse2
section .text
fm_strlen_sse2:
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
    pcmpeqb xmm1, xmm0          ; 每字节与 0 比较，相等则置 0xFF
    pmovmskb ecx, xmm1          ; 取出 16 个符号位
    test    ecx, ecx
    jnz     .tail
    add     rax, 16
    jmp     .loop
.tail:
    bsf     ecx, ecx            ; 第一个为 1 的位 = 第一个 0 字节
    add     rax, rcx
.done:
    sub     rax, rdi
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
```

### 4.2 memcpy：`movdqu` 循环 + 标量尾

```nasm
global fm_memcpy_sse2
section .text
fm_memcpy_sse2:
    mov     rax, rdi
    mov     rcx, rdx
    shr     rcx, 4              ; 16B 块数
    jz      .tail
.loop16:
    movdqu  xmm0, [rsi]
    movdqu  [rdi], xmm0
    add     rsi, 16
    add     rdi, 16
    dec     rcx
    jnz     .loop16
.tail:
    and     rdx, 15             ; 余数字节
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

section .note.GNU-stack noalloc noexec nowrite progbits
```

### 4.3 memset：`movd` + `punpck` + `pshufd` 广播

先把一个字节扩散成 16 个字节，再循环写：

```nasm
global fm_memset_sse2
section .text
fm_memset_sse2:
    mov     rax, rdi
    movd    xmm0, esi           ; 低字节 = c
    punpcklbw xmm0, xmm0        ; c -> 2 字节一份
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

section .note.GNU-stack noalloc noexec nowrite progbits
```

### 4.4 memcmp：`pcmpeqb` 全等判定 + `bsf` 定位首个差异

```nasm
global fm_memcmp_sse2
section .text
fm_memcmp_sse2:
    mov     rcx, rdx
    shr     rcx, 4
    jz      .tail
.loop16:
    movdqu  xmm0, [rdi]
    movdqu  xmm1, [rsi]
    pcmpeqb xmm0, xmm1
    pmovmskb r8d, xmm0
    cmp     r8d, 0xFFFF         ; 16 字节全等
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
    or      r8d, 0xFFFF0000     ; 只保留低 16 位，保证非空
    bsf     r8d, r8d
    movzx   eax, byte [rdi+r8]
    movzx   ecx, byte [rsi+r8]
    sub     eax, ecx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
```

### 4.5 AVX2：把 16 字节换成 32 字节

指令一一对应（`vmovdqr`/`vpcmpeqb`/`vpmovmskb`），额外两件事：

- 对齐要求变成 32 字节（`test rax, 31`）；
- **返回前必须 `vzeroupper`**，否则从 AVX 切回 SSE 会有转换惩罚（Skylake 上可达几十个周期）。

```nasm
global fm_strlen_avx2
section .text
fm_strlen_avx2:
    mov     rax, rdi
    test    rdi, 31
    jz      .vec
.prologue:
    cmp     byte [rax], 0
    je      .done
    inc     rax
    test    rax, 31
    jnz     .prologue
.vec:
    vpxor   ymm0, ymm0, ymm0
.loop:
    vmovdqa ymm1, [rax]
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1
    test    ecx, ecx
    jnz     .tail
    add     rax, 32
    jmp     .loop
.tail:
    bsf     ecx, ecx
    add     rax, rcx
    vzeroupper
.done:
    sub     rax, rdi
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
```

---

## 5. 运行时分派：三种做法

| 做法 | 优点 | 缺点 | 适用 |
| --- | --- | --- | --- |
| A. 编译期宏 `-DFASTMEM_SIMD_LEVEL=2/3` | 零运行开销，最简单 | 出一份二进制只能用一套 | 自行编译的场景 |
| B. 构造函数 + 函数指针（C shim） | 一份二进制通吃，易调试 | 每次调用多一次间接跳转（可被分支预测吃掉） | 默认推荐 |
| C. ELF `STT_GNU_IFUNC` | 零间接开销（加载期完成替换） | 只有 glibc/ELF 支持，符号调试略麻烦 | 追求极致（glibc 同款） |

做法 B 的形态（标量版改名为 `fm_memcpy_scalar`，对外只暴露 shim）：

```c
typedef void *(*memcpy_fn)(void *, const void *, size_t);

static memcpy_fn g_memcpy = fm_memcpy_sse2;   /* 基线：SSE2 */

__attribute__((constructor))
static void fastmem_dispatch(void)
{
    /* GCC 会连同 OSXSAVE / XGETBV 一起检查，比只看 CPUID 安全 */
    if (__builtin_cpu_supports("avx2"))
        g_memcpy = fm_memcpy_avx2;
}

void *fm_memcpy(void *dst, const void *src, size_t n)
{
    return g_memcpy(dst, src, n);
}
```

> 只查 CPUID 的 `AVX2` 位是不够的：还必须确认内核已经开启 YMM 状态保存（`CPUID.1:ECX.OSXSAVE=1` 且 `XGETBV` 的 bit1/bit2 为 1）。`__builtin_cpu_supports` 已经做了这两步。

---

## 6. 构建系统接入

### Makefile

```make
SRC := $(wildcard src/*.asm) $(wildcard src/simd/*.asm)
# 按文件区分 ISA，避免把 AVX2 目标混进基线
build/simd/%.o: src/simd/%.asm | build/simd
	$(ASM) $(CFLAGS) $< -o $@
```

### CMake

```cmake
add_library(fastmem_simd_examples STATIC
  examples/simd/strlen_sse2.asm
  examples/simd/memcpy_sse2.asm
  ...)
# 单个文件加宏：避免全局 -DFASTMEM_AVX2
set_source_files_properties(examples/simd/strlen_avx2.asm
  PROPERTIES COMPILE_FLAGS "-DFASTMEM_AVX2=1")
```

`CMAKE_ASM_NASM_OBJECT_FORMAT=elf64` 必须保留（Linux 默认是 32 位 `elf`，混进 64 位链接会直接失败）。

### CI

`examples/simd/` 里的示例已经接进 `cmake-ci.yml`：`ctest` 会先汇编这些 `.asm`，链接成可执行文件，再用随机长度/随机对齐的方式和标量版逐字节比对。**只有 Actions 上跑绿了才算验证通过，本地不需要装 nasm。**

---

## 7. 正确性与性能验证

1. **语义等价测试**（必须进 CI）
   随机长度（0～1024）、随机起始偏移（0～15/31，覆盖对齐与未对齐）、随机内容；对 `strlen/memcpy/memset/memcmp` 逐个和标量版 + libc 比对。边界必须显式覆盖：`n = 0`、`n = 15/16/17`、`n = 31/32/33`、全 0 与全 0xFF。
2. **页边界测试**
   把字符串/缓冲区放到页尾（`ptr = page_end - len`），验证不会越页读崩——这是 `strlen` 类函数最容易踩的坑。
3. **性能测量**
   `clock_gettime(CLOCK_MONOTONIC)` 统计吞吐（MB/s），固定核（`taskset -c 0`）跑，多轮取中位数。CI runner 是共享虚拟机，**只用来发现数量级退化，不要设硬阈值**，否则会因为邻居抖动随机变红。
4. **建议的收益预期**
   大块 `memcpy` 8K～1M：SSE2 相对标量通常提升一个数量级，AVX2 再高 30%～60%；`strlen` 短串（<32B）提升有限，长串收益明显。

---

## 8. 风险清单

- **越界读**：`strlen` 用 `movdqu` 未对齐读可能跨页 → 必须先对齐或做尾部保护。
- **检测不全**：只查 CPUID 不看 OS 状态，会在不支持 YMM 保存的虚拟机上崩（SIGILL）。
- **`vzeroupper` 缺失**：AVX→SSE 转换惩罚，混合调用时性能反而下降。
- **小尺寸退化**：所有函数都应保留"小尺寸走标量"的分支。
- **写越界**：`memset` 的向量写不能超过 `n`，尾部必须是标量。
- **`strcmp` 的掩码边界**：裁掉 NUL 之后字节时，掩码要包含 NUL 所在字节本身（`(2<<z)-1`，不是 `(1<<z)-1`）。只用 `(1<<z)-1` 时，"`abc` 与 `abcd`"这类只差在结束位的串会被判成相等——短串的 NUL 与长串的普通字节都落在 `z` 位，掩掉就看不见了。
- **AVX-512 降频**：客户端 CPU 上可能整体变慢，默认不要启用。
- **`rep movsb` 的适用面**：只在大于 ~1KB 的连续大块上更优，且 ARM/老 Intel 上不一定有加速。

---

## 9. 落地顺序建议

1. ~~`strlen` / `memcpy` / `memset` 的 SSE2 版本 + 等价测试~~ **已完成**：`src/strlen.asm`、`src/memcpy.asm`、`src/memset.asm` 已切换为 SSE2 实现，原标量代码以 `fm_strlen_scalar` / `fm_memcpy_scalar` / `fm_memset_scalar` 的名字保留（头文件已声明），`tests/test_fastmem.c` 里新增了 SIMD 与标量逐字节比对。
2. ~~`memchr` / `memcmp` / `strcmp` 的 SSE2 版本~~ **已完成**：三个函数的向量实现与标量参考实现并存，`strcmp` 先把第一个指针标量推进到块对齐，向量段用"对齐读 + 非对齐读"一次算出全等掩码与 NUL 掩码；测试覆盖 0..160 长度区间、命中/未命中、末字节改一位等分支。
3. ~~运行时检测 + 函数指针分派，接入 AVX2 版本~~ **已完成**：新增 `src/dispatch.c`，用 `__builtin_cpu_init()` + `__builtin_cpu_supports("avx2")` 在构造函数里选一次实现，公开符号 `fm_strlen` / `fm_memcpy` / `fm_memset` / `fm_memchr` / `fm_memcmp` / `fm_strcmp` 变成一次间接跳转；汇编实现改名为内部符号 `_fm_*_sse2` / `_fm_*_avx2`（不进头文件，避免在非 AVX2 机器上直接调用而 SIGILL）。`_fm_simd_level()` 返回实际档位（1=标量 2=SSE2 3=AVX2），测试与 CI 会打印它。
4. ~~建立基准脚本与退化管理（记录各函数的吞吐基线，只报警数量级退化）~~ **已完成**：新增 `bench/bench_fastmem.c`（按 函数/实现/尺寸 输出 CSV，每个数据点固定搬运约 48 MiB）、`bench/check_baseline.py`（默认只做表格报告，基线为空不失败）与 `bench/baseline.csv`（只收 dispatch 入口的下界），并加 `bench.yml` 在三套 runner 上跑：低于基线即判定退化、退出码 1，新增数据点只提示。
5. ~~大块路径再考虑 `rep movsb` 的启发式切换~~ **已完成**：新增 `src/memcpy_erms.asm`（`rep movsb`），dispatch 用 CPUID leaf 7 EBX bit 9 检测 ERMS，仅在 `n >= 4096` 时切到 rep movsb，小块仍走 AVX2/SSE2 循环；`_fm_has_erms()` 暴露检测结果，测试增加 4096～16384 的大块拷贝对照（含偏移 0～3、越界写检查）。bench 里 `erms` / `avx2` / `libc` 三列可直接看出门槛是否合适。
6. **主循环 64 字节展开**（第 4 步之后再做的追平优化）：`strlen` / `memchr` / `memcmp` / `strcmp` 的 AVX2 版本从"每轮 1×32B + 1 次分支"改成"每轮 2×32B、两个 `pmovmskb` 合并成一个 64 位掩码 + 1 次分支"。合并掩码的好处是分支次数减半、每轮循环体里的 `add/cmp/jmp` 开销摊薄到 64 字节；`bsf` 直接给出 0–63 的字节下标，不需要再区分落在哪一半。`strcmp` 在 64 位掩码上做"先定位 NUL、再用 `(1<<z)-1` 掩掉尾部"的判定，逻辑与 32B 版一致。`memcpy` / `memset` 不做这项改动——它们已经是纯搬运循环，展开只会增加代码体积。为了能同机 A/B，`bench/ab/*.asm` 保留了展开前的 32B 版本（符号 `_ab_*_avx2_32`，只进 bench 可执行文件、不进静态库），bench 输出里 `avx2` 与 `avx2_32B` 两列就是新旧实现的直接对比。

每一步保持"标量版仍在、测试仍绿"，避免一次性大改。

7. ~~合并"停止字节"判定，把每 64 字节的掩码搬运减半~~ **已完成**：上一步每 64 字节要 4 次 `vpmovmskb` + 2 次 `shl`/`or`，而 `pmovmskb` 只走单一端口、延迟 3 cycle，成了新瓶颈。改法是不再用位掩码表达"要不要停"，而用"字节是否变 0"表达：
   - `memcmp`：两对向量 `vpxor` 得差异位图，`vpor` 合并，`vptest` 一次判整块有无差异（`vptest` 只看结果是否全 0，不需要把掩码搬到通用寄存器）。
   - `strlen`：两块 `vpminub`——任一块该字节为 0，min 即为 0——再 `vpcmpeqb` + 一次 `vpmovmskb`。
   - `memchr`：两块 `vpcmpeqb` 后 `vpor`（0xFF 取或，命中位保留）+ `vptest`。
   - `strcmp`：`vpminub(a^b, a)` 的字节为 0 当且仅当 `a == b` 或 `a == 0`，正好就是"停止条件"；两块再 `vpminub` 合并成一份。
   代价是合并后丢掉了停止点的具体位置，所以命中之后改按 32B 精确重算掩码再 `bsf`——这段每次调用最多走一次，不在热路径。主循环因此从"4 次 movmsk + 2 次移位/或 + 1 次比较"降到"1 次 movmsk + 1 次判断"。

### 9.1 分派层的落地形态

```
调用方 ──> fm_memcpy (C 包装) ──> g_memcpy(函数指针)
                                   ├─ _fm_memcpy_avx2  (32B)
                                   └─ _fm_memcpy_sse2  (16B, 默认)
```

- 成本：每次调用多一次间接跳转（约 1–2 cycle，且分支预测稳定），远小于一次 64 KiB 拷贝的收益；不要指望在小尺寸（< 32 字节）调用上提速，那类调用本来就该走调用方的内联逻辑。
- 初始化：构造函数在 `main` 之前跑一次，`__builtin_cpu_init()` 保证 GCC 的 CPU 特性表已就绪；热路径里不再读 CPUID。
- 符号边界：`_fm_*` 前缀的符号一律视为内部实现，`include/fastmem.h` 只声明公开接口与 `*_scalar` 参考实现，CI 的 API 一致性检查按 `^fm_` 过滤，因此内部符号不会混进公开 ABI。

### 9.2 memcpy 的三级选择

```
n <  4096  ──> g_memcpy：AVX2(32B 循环) 或 SSE2(16B 循环)
n >= 4096  ──> _fm_memcpy_erms：rep movsb（仅当 CPUID leaf 7 EBX bit 9 = 1）
```

`rep movsb` 的启动开销固定，小拷贝会明显变慢，所以必须设尺寸门槛；门槛取 4 KiB 是保守值，实际拐点在 1～4 KiB 之间，用 `bench` 的 `erms` 与 `avx2` 两列可以按具体机器调整。ERMS 检测不走 `__builtin_cpu_supports("erms")`——GCC 的特性字符串表在旧版本里没有这一项，直接查 CPUID 位最稳。

### 9.3 基准与退化管理

- `bench/bench_fastmem.c`：6 个函数 × 6 个尺寸（16 / 64 / 256 / 1K / 4K / 64K）× 3～7 种实现，输出 `BENCH,func,impl,size,miB_s`。每个数据点固定搬运约 48 MiB，先热身再计时，结果对频率和调度抖动不敏感。`strlen` / `memchr` / `memcmp` / `strcmp` 四个函数带三档对照：`avx2`（当前实现）、`avx2_64mk`（64B 展开 + 掩码合并）、`avx2_32B`（展开前的 32B 循环），后两者来自 `bench/ab/*.asm`，只链接进 bench 可执行文件。
- `bench/baseline.csv`：只收 `dispatch` 入口的下界（floor ≈ 多台 runner 实测最小值的 0.4 倍）。设计目标是"抓数量级退化"，不是"保证性能可比"。
- `bench/check_baseline.py`：低于 floor 判失败；基线里没有的数据点只打印不判失败，避免新增测量点就把 CI 弄红。
- `.github/workflows/bench.yml`：三套 runner 并行，报告写进 job summary，原始 CSV 作为 artifact 上传。

