# fastmem 汇编代码逐行注释

本文对 `src/` 下全部 100 个 `.asm` 文件做逐行说明，解释每一行汇编指令在做什么，以及它和函数语义之间的关系。

## 阅读约定

- 目标平台：Linux x86_64，System V AMD64 ABI，NASM 语法。
- 每个源文件开头两行都是作者署名，内容固定，下文不再重复：

  ```asm
  ; Developer: Sreeraj
  ; GitHub: https://github.com/s-r-e-e-r-a-j
  ```

- 每个源文件最后一行都是下面这句，作用是告诉链接器栈不需要可执行权限（消除 GNU ld 的警告），下文不再重复：

  ```asm
  section .note.GNU-stack noalloc noexec nowrite
  ```

- `global fm_xxx` 把符号导出，供 C/C++ 链接；`section .text` 表示后面的内容放进代码段。
- `;` 之后是注释；以 `.` 开头的标签（如 `.loop`）是局部标签，只属于最近一个非局部标签。
- 文中的“第 N 个参数”按 C 原型从左往右数。

## 寄存器与调用约定速查

| 寄存器 | 在本文代码中的常见含义 |
| --- | --- |
| `rdi` | 第 1 个参数，通常是指针（dst / s / a / buf / str） |
| `rsi` | 第 2 个参数，通常是源指针、长度、字符或值 |
| `rdx` | 第 3 个参数，通常是长度、计数、字符或值 |
| `rcx` | 第 4 个参数，通常是长度、计数，也常被当作循环变量 |
| `r8` / `r9` / `r10` / `r11` | 第 5、6 个参数，或函数内部临时变量 |
| `rax` | 返回值；除法时是 `rdx:rax` 的被除数/商 |
| `al` / `sil` / `dl` / `cl` / `r8b` 等 | 对应寄存器的低 8 位，用来处理字节 |
| `ax` / `si` / `dx` / `cx` 等 | 对应寄存器的低 16 位 |
| `eax` / `esi` / `edx` / `ecx` 等 | 对应寄存器的低 32 位；写入 32 位会自动清零高 32 位 |
| `rbx` | 被调用者保存寄存器；函数里用到 `bl`/`bx`/`ebx` 时必须先 `push rbx`，返回前 `pop rbx` |

ABI 规定 `rdi, rsi, rdx, rcx, r8, r9, r10, r11, rax` 是调用者保存寄存器，`rbx, rbp, r12–r15` 是被调用者保存寄存器。

## 常用指令与固定套路

| 写法 | 作用 |
| --- | --- |
| `test rdx, rdx` | 按位与但只更新标志位；`rdx == 0` 时置零标志 ZF |
| `jz label` / `je label` | ZF=1 时跳转（相等或为零） |
| `jnz label` / `jne label` | ZF=0 时跳转（不等或非零） |
| `cmp a, b` | 计算 `a - b` 并更新标志位，不保存结果 |
| `jb` / `ja` / `jbe` / `jae` | 无符号比较：小于 / 大于 / 小于等于 / 大于等于时跳转 |
| `jl` / `jg` / `jle` / `jge` | 有符号比较时跳转 |
| `movzx eax, byte [p]` | 取 1 字节并零扩展到 32 位 |
| `movsx eax, al` | 把 8 位值按有符号数扩展到 32 位 |
| `inc p` / `dec n` | 指针后移 1 字节 / 计数减 1 |
| `xor eax, eax` | 最快的“清零”写法 |
| `lea rax, [rdi + rsi - 1]` | 只做地址运算，不访问内存 |
| `div rcx` | 无符号除法：`rdx:rax / rcx`，商进 `rax`，余数进 `rdx`（做除法前必须清零 `rdx`） |
| `cmove rax, rdi` | 上一条 `cmp` 结果为相等时，把 `rdi` 复制到 `rax` |
| `push` / `pop` | 保存/恢复寄存器，常用于 `rbx` |

下面按“内存函数 → 字符串函数 → 工具函数”的顺序逐个文件说明。

---

# 一、内存函数（mem*）

## fm_bzero — `src/bzero.asm`

**原型**：`void fm_bzero(void *s, size_t n)`
**寄存器**：`rdi = s`，`rsi = n`

```asm
global fm_bzero            ; 导出符号 fm_bzero
section .text              ; 进入代码段
fm_bzero:                  ; 函数入口
    xor eax, eax           ; eax = 0，下面用 al 作为要写入的 0 字节
.loop:                     ; 循环起点
    test rsi, rsi          ; 判断剩余字节数 n 是否为 0
    jz .done               ; n == 0，结束
    mov [rdi], al          ; 把 0 写入当前字节 *s
    inc rdi                ; 指针后移 1 字节
    dec rsi                ; n 减 1
    jmp .loop              ; 回到循环开头
.done:                     ; 结束标签
    ret                    ; 返回（无返回值）
```

**说明**：逐字节把 `n` 个字节清零，等价于 `memset(s, 0, n)`。

## fm_memall_eq — `src/memall_eq.asm`

**原型**：`int fm_memall_eq(const void *buf, size_t len, int byte)`
**寄存器**：`rdi = buf`，`rsi = len`，`dl = byte`

```asm
global fm_memall_eq        ; 导出符号
section .text              ; 代码段
fm_memall_eq:              ; 函数入口
    test rsi, rsi          ; len 是否为 0
    jz .true               ; 长度为 0 时视为“全部相等”，直接返回 1
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取出当前字节
    cmp al, dl             ; 和目标任务字节 byte 比较
    jne .false             ; 不相等，返回 0
    inc rdi                ; 指针后移
    dec rsi                ; 剩余长度减 1
    jnz .loop              ; 还有字节就继续
.true:                     ; 全部相等
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 发现不同字节
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：检查整块内存是否全部等于同一个字节。

## fm_memavg — `src/memavg.asm`

**原型**：`uint8_t fm_memavg(const void *ptr, size_t n)`
**寄存器**：`rdi = ptr`，`rsi = n`，返回 `rax` 的低 8 位

```asm
global fm_memavg           ; 导出符号
section .text              ; 代码段
fm_memavg:                 ; 函数入口
    test rsi, rsi          ; n 是否为 0
    jz .zero               ; 为 0 时直接返回 0，避免除零
    xor rax, rax           ; rax = 0，作为累加和
    mov rcx, rsi           ; rcx = n，保存除数
.loop:                     ; 循环起点
    movzx rdx, byte [rdi]  ; 取出 1 字节并零扩展到 64 位
    add rax, rdx           ; 累加和 += 当前字节
    inc rdi                ; 指针后移
    dec rsi                ; 剩余计数减 1
    jnz .loop              ; 未遍历完则继续
    xor rdx, rdx           ; 除法前清零 rdx（rdx:rax 是 128 位被除数）
    div rcx                ; rax = 总和 / n，即平均值
    ret                    ; 返回平均值
.zero:                     ; n == 0 的分支
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：返回所有字节的算术平均值，空缓冲区返回 0。

## fm_memcasecmp — `src/memcasecmp.asm`

**原型**：`int fm_memcasecmp(const void *a, const void *b, size_t len)`
**寄存器**：`rdi = a`，`rsi = b`，`rdx = len`

```asm
global fm_memcasecmp       ; 导出符号
section .text              ; 代码段
fm_memcasecmp:             ; 函数入口
    test rdx, rdx          ; len 是否为 0
    jz .equal              ; 长度为 0 视为相等
.loop:                     ; 循环起点
    mov al, [rdi]          ; al = *a
    mov cl, [rsi]          ; cl = *b
    or al, 0x20            ; 把 al 的第 5 位置 1（大写字母变成小写）
    or cl, 0x20            ; 对 cl 做同样处理
    cmp al, cl             ; 比较转换后的两个字节
    jne .diff              ; 不同则跳去计算差值
    inc rdi                ; a 指针后移
    inc rsi                ; b 指针后移
    dec rdx                ; 剩余长度减 1
    jnz .loop              ; 未比较完则继续
.equal:                    ; 全部相同（或 len == 0）
    xor eax, eax           ; 返回 0
    ret                    ; 返回
.diff:                     ; 发现不同
    movzx eax, al          ; al 零扩展成 32 位
    movzx ecx, cl          ; cl 零扩展成 32 位
    sub eax, ecx           ; 返回 a - b
    ret                    ; 返回
```

**说明**：忽略 ASCII 大小写比较内存块。`or 0x20` 只对字母可靠，非字母字节也会被改写，但双方做同样变换后仍能判断是否相等。

## fm_memccpy — `src/memccpy.asm`

**原型**：`void *fm_memccpy(void *dst, const void *src, int c, size_t n)`
**寄存器**：`rdi = dst`，`rsi = src`，`dl = c`，`rcx = n`

```asm
global fm_memccpy          ; 导出符号
section .text              ; 代码段
fm_memccpy:                ; 函数入口
    test rcx, rcx          ; n 是否为 0
    jz .null               ; n == 0，直接返回 NULL
.loop:                     ; 循环起点
    mov al, [rsi]          ; 从 src 读一个字节
    mov [rdi], al          ; 写入 dst
    inc rsi                ; src 后移
    inc rdi                ; dst 后移
    cmp al, dl             ; 刚复制的字节是否等于 c
    je .found              ; 等于则停止复制
    dec rcx                ; 剩余字节数减 1
    jnz .loop              ; 还没复制完则继续
.null:                     ; 未找到 c（或 n == 0）
    xor rax, rax           ; 返回 NULL
    ret                    ; 返回
.found:                    ; 找到了 c
    mov rax, rdi           ; 返回 dst 中 c 之后的那个位置
    ret                    ; 返回
```

**说明**：复制到 `c` 为止（包含 `c`）。找不到 `c` 返回 `NULL`，找到则返回 `dst` 中 `c` 的下一个位置。

## fm_memchr — `src/memchr.asm`

**原型**：`void *fm_memchr(const void *s, int c, size_t n)`
**寄存器**：`rdi = s`，`sil = c`，`rdx = n`

```asm
global fm_memchr           ; 导出符号
section .text              ; 代码段
fm_memchr:                 ; 函数入口
.loop:                     ; 循环起点
    test rdx, rdx          ; 剩余长度是否为 0
    jz .notfound           ; 为 0 表示找不到
    cmp byte [rdi], sil    ; 当前字节是否等于 c
    je .found              ; 相等则找到
    inc rdi                ; 指针后移
    dec rdx                ; 长度减 1
    jmp .loop              ; 继续查找
.found:                    ; 找到目标字节
    mov rax, rdi           ; 返回该字节地址
    ret                    ; 返回
.notfound:                 ; 未找到
    xor rax, rax           ; 返回 NULL
    ret                    ; 返回
```

**说明**：在 `n` 字节范围内正向查找第一个等于 `c` 的字节。

## fm_memchr2 — `src/memchr2.asm`

**原型**：`void *fm_memchr2(const void *ptr, int a, int b, size_t n)`
**寄存器**：`rdi = ptr`，`sil = a`，`dl = b`，`rcx = n`

```asm
global fm_memchr2          ; 导出符号
section .text              ; 代码段
fm_memchr2:                ; 函数入口
.loop:                     ; 循环起点
    test rcx, rcx          ; 剩余长度是否为 0
    jz .notfound           ; 为 0 则找不到
    mov al, [rdi]          ; 取出当前字节
    cmp al, sil            ; 是否等于第一个目标字符 a
    je .found              ; 相等则找到
    cmp al, dl             ; 是否等于第二个目标字符 b
    je .found              ; 相等则找到
    inc rdi                ; 指针后移
    dec rcx                ; 长度减 1
    jmp .loop              ; 继续
.found:                    ; 找到任意一个目标字符
    mov rax, rdi           ; 返回其地址
    ret                    ; 返回
.notfound:                 ; 都没找到
    xor eax, eax           ; 返回 NULL
    ret                    ; 返回
```

**说明**：一次扫描查找两个候选字节中任意一个首次出现的位置。

## fm_memchr3 — `src/memchr3.asm`

**原型**：`void *fm_memchr3(const void *buf, int a, int b, int c, size_t n)`
**寄存器**：`rdi = buf`，`sil = a`，`dl = b`，`cl = c`，`r8 = n`

```asm
global fm_memchr3          ; 导出符号
section .text              ; 代码段
fm_memchr3:                ; 函数入口
.loop:                     ; 循环起点
    test r8, r8            ; 剩余长度是否为 0
    jz .not_found          ; 为 0 表示找不到
    mov al, [rdi]          ; 取出当前字节
    cmp al, sil            ; 是否等于 a
    je .found              ; 相等则找到
    cmp al, dl             ; 是否等于 b
    je .found              ; 相等则找到
    cmp al, cl             ; 是否等于 c
    je .found              ; 相等则找到
    inc rdi                ; 指针后移
    dec r8                 ; 长度减 1
    jmp .loop              ; 继续
.found:                    ; 找到任意一个目标字符
    mov rax, rdi           ; 返回其地址
    ret                    ; 返回
.not_found:                ; 都没找到
    xor eax, eax           ; 返回 NULL
    ret                    ; 返回
```

**说明**：一次扫描查找三个候选字节中任意一个首次出现的位置。

## fm_memchr_not — `src/memchr_not.asm`

**原型**：`void *fm_memchr_not(const void *buf, int c, size_t len)`
**寄存器**：`rdi = buf`，`sil = c`，`rdx = len`

```asm
global fm_memchr_not       ; 导出符号
section .text              ; 代码段
fm_memchr_not:             ; 函数入口
.loop:                     ; 循环起点
    test rdx, rdx          ; 剩余长度是否为 0
    jz .notfound           ; 为 0 则没找到
    mov al, [rdi]          ; 取出当前字节
    cmp al, sil            ; 是否等于 c
    jne .found             ; 不等于 c 正是要找的字节
    inc rdi                ; 相等则继续往后
    dec rdx                ; 长度减 1
    jmp .loop              ; 继续
.found:                    ; 找到第一个不等于 c 的字节
    mov rax, rdi           ; 返回其地址
    ret                    ; 返回
.notfound:                 ; 全部字节都等于 c
    xor rax, rax           ; 返回 NULL
    ret                    ; 返回
```

**说明**：查找第一个“不等于 `c`”的字节。

## fm_memclear_range — `src/memclear_range.asm`

**原型**：`void fm_memclear_range(void *ptr, size_t start, size_t len)`
**寄存器**：`rdi = ptr`，`rsi = start`，`rdx = len`

```asm
global fm_memclear_range   ; 导出符号
section .text              ; 代码段
fm_memclear_range:         ; 函数入口
    add rdi, rsi           ; 指针移动到 ptr + start
    xor al, al             ; al = 0，准备写入 0
.loop:                     ; 循环起点
    test rdx, rdx          ; 剩余长度是否为 0
    jz .done               ; 为 0 则结束
    mov [rdi], al          ; 把 0 写入当前字节
    inc rdi                ; 指针后移
    dec rdx                ; 长度减 1
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回
```

**说明**：从 `ptr + start` 开始清零 `len` 个字节，是“区间清零”。

## fm_memcmp — `src/memcmp.asm`

**原型**：`int fm_memcmp(const void *a, const void *b, size_t n)`
**寄存器**：`rdi = a`，`rsi = b`，`rdx = n`

```asm
global fm_memcmp           ; 导出符号
section .text              ; 代码段
fm_memcmp:                 ; 函数入口
    push rbx               ; 保存被调用者保存寄存器 rbx（后面要用 bl）
    test rdx, rdx          ; n 是否为 0
    jz .eq                 ; 为 0 视为相等
.loop:                     ; 循环起点
    mov al, [rdi]          ; al = *a
    mov bl, [rsi]          ; bl = *b
    cmp al, bl             ; 比较两个字节
    jne .diff              ; 不同则计算差值
    inc rdi                ; a 指针后移
    inc rsi                ; b 指针后移
    dec rdx                ; 剩余长度减 1
    jnz .loop              ; 未比较完则继续
.eq:                       ; 完全相等（或 n == 0）
    xor eax, eax           ; 返回 0
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
.diff:                     ; 发现不同字节
    movzx eax, al          ; al 零扩展成 32 位
    movzx ebx, bl          ; bl 零扩展成 32 位
    sub eax, ebx           ; 返回 a 的字节 - b 的字节
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
```

**说明**：按无符号字节比较，返回第一个不同字节的差值；完全相等返回 0。

## fm_memcount — `src/memcount.asm`

**原型**：`size_t fm_memcount(const void *s, int c, size_t n)`
**寄存器**：`rdi = s`，`sil = c`，`rdx = n`

```asm
global fm_memcount         ; 导出符号
section .text              ; 代码段
fm_memcount:               ; 函数入口
    xor rax, rax           ; rax = 0，计数器
    test rdx, rdx          ; n 是否为 0
    jz .done               ; 为 0 直接返回 0
.loop:                     ; 循环起点
    mov cl, [rdi]          ; 取出当前字节
    cmp cl, sil            ; 是否等于 c
    jne .next              ; 不等于则跳过计数
    inc rax                ; 相等，计数加 1
.next:                     ; 移动到下一字节
    inc rdi                ; 指针后移
    dec rdx                ; 剩余长度减 1
    jnz .loop              ; 未遍历完则继续
.done:                     ; 结束
    ret                    ; 返回计数
```

**说明**：统计 `n` 字节范围内等于 `c` 的字节个数。

## fm_memcpy — `src/memcpy.asm`

**原型**：`void *fm_memcpy(void *dst, const void *src, size_t n)`
**寄存器**：`rdi = dst`，`rsi = src`，`rdx = n`

```asm
global fm_memcpy           ; 导出符号
section .text              ; 代码段
fm_memcpy:                 ; 函数入口
    mov rax, rdi           ; 先把 dst 存入 rax，作为返回值
    test rdx, rdx          ; n 是否为 0
    jz .done               ; 为 0 则什么都不复制
.loop:                     ; 循环起点
    mov cl, [rsi]          ; 从 src 读一个字节
    mov [rdi], cl          ; 写入 dst
    inc rsi                ; src 后移
    inc rdi                ; dst 后移
    dec rdx                ; 剩余长度减 1
    jnz .loop              ; 未复制完则继续
.done:                     ; 结束
    ret                    ; 返回 dst
```

**说明**：逐字节复制 `n` 个字节，返回 `dst`。不处理内存重叠。

## fm_memdiff — `src/memdiff.asm`

**原型**：`size_t fm_memdiff(const void *a, const void *b, size_t n)`
**寄存器**：`rdi = a`，`rsi = b`，`rdx = n`

```asm
global fm_memdiff          ; 导出符号
section .text              ; 代码段
fm_memdiff:                ; 函数入口
    push rbx               ; 保存 rbx（后面用 bl）
    xor rax, rax           ; rax = 0，同时作为下标 i
.loop:                     ; 循环起点
    cmp rax, rdx           ; i 是否已经等于 n
    je .equal              ; 全部相同
    mov cl, [rdi + rax]    ; cl = a[i]
    mov bl, [rsi + rax]    ; bl = b[i]
    cmp cl, bl             ; 比较两个字节
    jne .done              ; 不同则 rax 就是首个不同位置
    inc rax                ; i 加 1
    jmp .loop              ; 继续
.equal:                    ; 没有差异
    mov rax, rdx           ; 返回 n
.done:                     ; 结束
    pop rbx                ; 恢复 rbx
    ret                    ; 返回首个不同字节的下标，或 n
```

**说明**：返回两块内存第一个不同字节的下标；完全相同返回 `n`。

## fm_memends_with — `src/memends_with.asm`

**原型**：`bool fm_memends_with(const void *buf, size_t len, const void *suffix, size_t suffix_len)`
**寄存器**：`rdi = buf`，`rsi = len`，`rdx = suffix`，`rcx = suffix_len`

```asm
global fm_memends_with     ; 导出符号
section .text              ; 代码段
fm_memends_with:           ; 函数入口
    cmp rcx, rsi           ; suffix_len 和 buf 长度比较
    ja .false              ; 后缀比原串还长，不可能匹配
    sub rsi, rcx           ; rsi = len - suffix_len
    add rdi, rsi           ; rdi 指向 buf 中与后缀对齐的起始位置
.loop:                     ; 循环起点
    test rcx, rcx          ; 后缀长度是否为 0
    jz .true               ; 空后缀视为匹配
    mov al, [rdi]          ; 取 buf 对应字节
    cmp al, [rdx]          ; 与 suffix 当前字节比较
    jne .false             ; 不同则失败
    inc rdi                ; buf 指针后移
    inc rdx                ; suffix 指针后移
    dec rcx                ; 剩余后缀长度减 1
    jmp .loop              ; 继续
.true:                     ; 匹配成功
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 匹配失败
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断 `buf` 是否以 `suffix` 结尾，空后缀返回真。

## fm_memfill_increment — `src/memfill_increment.asm`

**原型**：`void fm_memfill_increment(void *dst, uint8_t start_value, size_t len)`
**寄存器**：`rdi = dst`，`sil = start_value`，`rdx = len`

```asm
global fm_memfill_increment ; 导出符号
section .text              ; 代码段
fm_memfill_increment:      ; 函数入口
    mov al, sil            ; al = 起始值
.loop:                     ; 循环起点
    test rdx, rdx          ; 剩余长度是否为 0
    jz .done               ; 为 0 则结束
    mov [rdi], al          ; 写入当前值
    inc al                 ; 值加 1（8 位，超过 255 自动回绕）
    inc rdi                ; 指针后移
    dec rdx                ; 长度减 1
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回
```

**说明**：从 `start_value` 开始，依次写入递增的字节序列。

## fm_memfindnot — `src/memfindnot.asm`

**原型**：`void *fm_memfindnot(const void *ptr, int value, size_t n)`
**寄存器**：`rdi = ptr`，`sil = value`，`rdx = n`

```asm
global fm_memfindnot       ; 导出符号
section .text              ; 代码段
fm_memfindnot:             ; 函数入口
.loop:                     ; 循环起点
    test rdx, rdx          ; 剩余长度是否为 0
    jz .notfound           ; 为 0 则没找到
    mov al, [rdi]          ; 取出当前字节
    cmp al, sil            ; 是否等于 value
    jne .found             ; 不等于 value 就是目标
    inc rdi                ; 等于则继续
    dec rdx                ; 长度减 1
    jmp .loop              ; 继续
.found:                    ; 找到第一个不同的字节
    mov rax, rdi           ; 返回其地址
    ret                    ; 返回
.notfound:                 ; 全部等于 value
    xor eax, eax           ; 返回 NULL
    ret                    ; 返回
```

**说明**：与 `fm_memchr_not` 逻辑相同，查找第一个不等于 `value` 的字节。

## fm_memfirst_index — `src/memfirst_index.asm`

**原型**：`ssize_t fm_memfirst_index(const void *buf, int c, size_t n)`
**寄存器**：`rdi = buf`，`sil = c`，`rdx = n`

```asm
global fm_memfirst_index   ; 导出符号
section .text              ; 代码段
fm_memfirst_index:         ; 函数入口
    xor rcx, rcx           ; rcx = 0，作为下标 i
.loop:                     ; 循环起点
    cmp rcx, rdx           ; i 是否已经等于 n
    je .not_found          ; 扫描完仍未找到
    cmp byte [rdi+rcx], sil ; buf[i] 是否等于 c
    je .found              ; 相等则找到
    inc rcx                ; i 加 1
    jmp .loop              ; 继续
.found:                    ; 找到
    mov rax, rcx           ; 返回下标
    ret                    ; 返回
.not_found:                ; 未找到
    mov rax, -1            ; 返回 -1
    ret                    ; 返回
```

**说明**：返回第一个等于 `c` 的字节下标，找不到返回 `-1`。

## fm_memhas — `src/memhas.asm`

**原型**：`int fm_memhas(const void *buf, size_t len, unsigned char byte)`
**寄存器**：`rdi = buf`，`rsi = len`，`dl = byte`

```asm
global fm_memhas           ; 导出符号
section .text              ; 代码段
fm_memhas:                 ; 函数入口
.loop:                     ; 循环起点
    test rsi, rsi          ; 剩余长度是否为 0
    jz .not_found          ; 为 0 表示没有该字节
    mov al, [rdi]          ; 取出当前字节
    cmp al, dl             ; 是否等于 byte
    je .found              ; 相等则存在
    inc rdi                ; 指针后移
    dec rsi                ; 长度减 1
    jmp .loop              ; 继续
.found:                    ; 存在
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.not_found:                ; 不存在
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断内存块中是否含有某个字节，返回布尔值。

## fm_memhash64 — `src/memhash64.asm`

**原型**：`uint64_t fm_memhash64(const void *ptr, size_t n)`
**寄存器**：`rdi = ptr`，`rsi = n`

```asm
global fm_memhash64        ; 导出符号
section .text              ; 代码段
fm_memhash64:              ; 函数入口
    mov rax, 0             ; 哈希初值 = 0
.loop:                     ; 循环起点
    test rsi, rsi          ; 剩余长度是否为 0
    jz .done               ; 为 0 则结束
    imul rax, rax, 131     ; hash *= 131
    movzx rcx, byte [rdi]  ; 取当前字节并零扩展
    add rax, rcx           ; hash += 当前字节
    inc rdi                ; 指针后移
    dec rsi                ; 长度减 1
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回 64 位哈希值
```

**说明**：经典的 `hash = hash * 131 + byte` 多项式哈希；空数据返回 0。

## fm_memindex — `src/memindex.asm`

**原型**：`size_t fm_memindex(const void *buf, size_t len, int byte)`
**寄存器**：`rdi = buf`，`rsi = len`，`dl = byte`

```asm
global fm_memindex         ; 导出符号
section .text              ; 代码段
fm_memindex:               ; 函数入口
    xor rcx, rcx           ; rcx = 0，作为下标 i
.loop:                     ; 循环起点
    cmp rcx, rsi           ; i 是否已经等于 len
    je .notfound           ; 扫描完仍未找到
    mov al, [rdi + rcx]    ; al = buf[i]
    cmp al, dl             ; 是否等于 byte
    je .found              ; 相等则找到
    inc rcx                ; i 加 1
    jmp .loop              ; 继续
.found:                    ; 找到
    mov rax, rcx           ; 返回下标
    ret                    ; 返回
.notfound:                 ; 未找到
    mov rax, -1            ; 返回 -1（按 size_t 解释为最大无符号数）
    ret                    ; 返回
```

**说明**：与 `fm_memfirst_index` 类似，但返回类型是 `size_t`，找不到时用 `-1` 表示。

## fm_memisuniform — `src/memisuniform.asm`

**原型**：`int fm_memisuniform(const void *ptr, size_t n)`
**寄存器**：`rdi = ptr`，`rsi = n`

```asm
global fm_memisuniform     ; 导出符号
section .text              ; 代码段
fm_memisuniform:           ; 函数入口
    cmp rsi, 1             ; n 是否 <= 1
    jbe .true              ; 0 或 1 个字节必然“全部相同”
    mov al, [rdi]          ; 取第一个字节作为基准
    inc rdi                ; 指针后移
    dec rsi                ; 剩余长度减 1
.loop:                     ; 循环起点
    cmp [rdi], al          ; 当前字节是否等于基准
    jne .false             ; 不同则不是均匀的
    inc rdi                ; 指针后移
    dec rsi                ; 长度减 1
    jnz .loop              ; 未比较完则继续
.true:                     ; 所有字节相同
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 出现不同字节
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断整块内存是否所有字节都相同。

## fm_memiszero — `src/memiszero.asm`

**原型**：`int fm_memiszero(const void *buf, size_t len)`
**寄存器**：`rdi = buf`，`rsi = len`

```asm
global fm_memiszero        ; 导出符号
section .text              ; 代码段
fm_memiszero:              ; 函数入口
.loop:                     ; 循环起点
    test rsi, rsi          ; 剩余长度是否为 0
    jz .yes                ; 全部检查完且都是 0
    mov al, [rdi]          ; 取出当前字节
    test al, al            ; 是否为 0
    jnz .no                ; 非 0 则失败
    inc rdi                ; 指针后移
    dec rsi                ; 长度减 1
    jmp .loop              ; 继续
.no:                       ; 发现非 0 字节
    xor eax, eax           ; 返回 0
    ret                    ; 返回
.yes:                      ; 全部为 0
    mov eax, 1             ; 返回 1
    ret                    ; 返回
```

**说明**：判断整块内存是否全为 0；空内存返回 1。

## fm_memlast_index — `src/memlast_index.asm`

**原型**：`ssize_t fm_memlast_index(const void *buf, int c, size_t n)`
**寄存器**：`rdi = buf`，`sil = c`，`rdx = n`

```asm
global fm_memlast_index    ; 导出符号
section .text              ; 代码段
fm_memlast_index:          ; 函数入口
    test rdx, rdx          ; n 是否为 0
    jz .not_found          ; 为 0 直接返回 -1
    mov rcx, rdx           ; rcx = n，准备从末尾往前扫描
.loop:                     ; 循环起点
    dec rcx                ; 下标减 1（第一次得到 n-1）
    cmp byte [rdi+rcx], sil ; buf[rcx] 是否等于 c
    je .found              ; 相等则找到
    test rcx, rcx          ; 是否已经扫描到下标 0
    jnz .loop              ; 还没到 0 就继续往前
.not_found:                ; 未找到
    mov rax, -1            ; 返回 -1
    ret                    ; 返回
.found:                    ; 找到
    mov rax, rcx           ; 返回下标
    ret                    ; 返回
```

**说明**：从后往前查找最后一个等于 `c` 的字节下标。

## fm_memmem — `src/memmem.asm`

**原型**：`void *fm_memmem(const void *haystack, size_t haystack_len, const void *needle, size_t needle_len)`
**寄存器**：`rdi = haystack`，`rsi = haystack_len`，`rdx = needle`，`rcx = needle_len`

```asm
global fm_memmem           ; 导出符号
section .text              ; 代码段
fm_memmem:                 ; 函数入口
    test rcx, rcx          ; needle_len 是否为 0
    je .found              ; 空模式串：直接返回 haystack
    cmp rcx, rsi           ; needle_len 是否大于 haystack_len
    ja .notfound           ; 模式串更长，不可能找到
    mov r8, rsi            ; r8 = haystack_len
    sub r8, rcx            ; r8 = 最后一个可能的起始下标
    xor r9, r9             ; r9 = 外层下标（haystack 中尝试的起点）
.outer:                    ; 外层循环
    cmp r9, r8             ; 起点是否超过最后可能位置
    ja .notfound           ; 超过则未找到
    xor r10, r10           ; r10 = 内层下标（needle 中位置）
.inner:                    ; 内层比较循环
    cmp r10, rcx           ; needle 是否已经比完
    je .match              ; 全部相同，匹配成功
    mov r11, r9            ; r11 = 外层起点
    add r11, r10           ; r11 = haystack 中当前比较位置
    mov al, [rdi + r11]    ; al = haystack[r9 + r10]
    cmp al, [rdx + r10]    ; 与 needle[r10] 比较
    jne .next              ; 不同则换下一个起点
    inc r10                ; 相同则继续比较下一个字节
    jmp .inner             ; 回到内层循环
.next:                     ; 当前起点匹配失败
    inc r9                 ; 起点后移
    jmp .outer             ; 重新尝试
.match:                    ; 匹配成功
    lea rax, [rdi + r9]    ; 返回 haystack 中的匹配地址
    ret                    ; 返回
.found:                    ; needle_len == 0 的特殊情况
    mov rax, rdi           ; 返回 haystack
    ret                    ; 返回
.notfound:                 ; 未找到
    xor eax, eax           ; 返回 NULL
    ret                    ; 返回
```

**说明**：朴素子串查找，返回第一次匹配的地址；空模式串返回 `haystack`。

## fm_memmove — `src/memmove.asm`

**原型**：`void *fm_memmove(void *dst, const void *src, size_t n)`
**寄存器**：`rdi = dst`，`rsi = src`，`rdx = n`

```asm
extern fm_memcpy           ; 声明外部符号 fm_memcpy
global fm_memmove          ; 导出符号
section .text              ; 代码段
fm_memmove:                ; 函数入口
    mov rax, rdi           ; 保存 dst 作为返回值
    test rdx, rdx          ; n 是否为 0
    jz .done               ; 为 0 则直接返回
    cmp rdi, rsi           ; dst 和 src 是否相同
    je .done               ; 同一块内存无需复制
    mov rcx, rsi           ; rcx = src
    add rcx, rdx           ; rcx = src + n（源区间末尾）
    cmp rdi, rsi           ; dst 是否在 src 之前
    jb .forward            ; 是，正向复制不会覆盖未读数据
    cmp rdi, rcx           ; dst 是否已经 >= src + n
    jae .forward            ; 是，两区间不重叠，正向复制安全
    lea rsi, [rsi+rdx-1]   ; 否则有重叠且 dst 在后面，从末尾开始
    lea rdi, [rdi+rdx-1]   ; dst 也指向最后一个字节
.backward:                 ; 反向复制循环
    mov r8b, [rsi]         ; 从源末尾读一个字节
    mov [rdi], r8b         ; 写到目标末尾
    dec rsi                ; 源指针前移
    dec rdi                ; 目标指针前移
    dec rdx                ; 剩余长度减 1
    jnz .backward          ; 未复制完则继续
    ret                    ; 返回 dst（rax 中已保存）
.forward:                  ; 正向复制分支
    jmp fm_memcpy          ; 尾调用 fm_memcpy（rax 已是 dst）
.done:                     ; 无需复制
    ret                    ; 返回 dst
```

**说明**：处理内存重叠：`dst` 在 `src` 后面且区间重叠时从后往前复制，否则直接复用 `fm_memcpy`。

## fm_memne — `src/memne.asm`

**原型**：`int fm_memne(const void *a, const void *b, size_t len)`
**寄存器**：`rdi = a`，`rsi = b`，`rdx = len`

```asm
global fm_memne            ; 导出符号
section .text              ; 代码段
fm_memne:                  ; 函数入口
.loop:                     ; 循环起点
    test rdx, rdx          ; 剩余长度是否为 0
    jz .equal              ; 全部比较完，没有差异
    mov al, [rdi]          ; al = *a
    cmp al, [rsi]          ; 与 *b 比较
    jne .notequal          ; 不同，说明两块内存不相等
    inc rdi                ; a 指针后移
    inc rsi                ; b 指针后移
    dec rdx                ; 长度减 1
    jmp .loop              ; 继续
.notequal:                 ; 发现差异
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.equal:                    ; 完全相同
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断两块内存是否“不相等”，任意一个字节不同就返回 1。

## fm_memnot — `src/memnot.asm`

**原型**：`void *fm_memnot(void *s, size_t n)`
**寄存器**：`rdi = s`，`rsi = n`

```asm
global fm_memnot           ; 导出符号
section .text              ; 代码段
fm_memnot:                 ; 函数入口
    mov rax, rdi           ; 保存原始指针作为返回值
    test rsi, rsi          ; n 是否为 0
    jz .done               ; 为 0 则直接返回
.loop:                     ; 循环起点
    mov cl, [rdi]          ; 取出当前字节
    not cl                 ; 按位取反
    mov [rdi], cl          ; 写回原位置
    inc rdi                ; 指针后移
    dec rsi                ; 长度减 1
    jnz .loop              ; 未处理完则继续
.done:                     ; 结束
    ret                    ; 返回原始指针
```

**说明**：原地对 `n` 个字节逐位取反，返回原指针。

## fm_mempcpy — `src/mempcpy.asm`

**原型**：`void *fm_mempcpy(void *dst, const void *src, size_t n)`
**寄存器**：`rdi = dst`，`rsi = src`，`rdx = n`

```asm
global fm_mempcpy          ; 导出符号
section .text              ; 代码段
fm_mempcpy:                ; 函数入口
    test rdx, rdx          ; n 是否为 0
    jz .done               ; 为 0 则不复制
.loop:                     ; 循环起点
    mov al, [rsi]          ; 从 src 读一个字节
    mov [rdi], al          ; 写入 dst
    inc rsi                ; src 后移
    inc rdi                ; dst 后移
    dec rdx                ; 剩余长度减 1
    jnz .loop              ; 未复制完则继续
.done:                     ; 结束
    mov rax, rdi           ; 返回复制结束后的 dst 指针（指向末尾之后）
    ret                    ; 返回
```

**说明**：与 `memcpy` 相同地复制，但返回 `dst + n` 而不是 `dst`。

## fm_memrchr — `src/memrchr.asm`

**原型**：`void *fm_memrchr(const void *s, int c, size_t n)`
**寄存器**：`rdi = s`，`sil = c`，`rdx = n`

```asm
global fm_memrchr          ; 导出符号
section .text              ; 代码段
fm_memrchr:                ; 函数入口
    test rdx, rdx          ; n 是否为 0
    jz .notfound           ; 为 0 则找不到
    lea rdi, [rdi+rdx-1]   ; rdi 指向最后一个字节 s[n-1]
.loop:                     ; 从后往前的循环
    cmp byte [rdi], sil    ; 当前字节是否等于 c
    je .found              ; 相等则找到
    dec rdi                ; 指针前移
    dec rdx                ; 剩余待检查字节数减 1
    jnz .loop              ; 还没检查完则继续
.notfound:                 ; 未找到
    xor rax, rax           ; 返回 NULL
    ret                    ; 返回
.found:                    ; 找到
    mov rax, rdi           ; 返回该字节地址
    ret                    ; 返回
```

**说明**：从后往前查找最后一个等于 `c` 的字节。

## fm_memrepeat — `src/memrepeat.asm`

**原型**：`void fm_memrepeat(void *dst, const void *src, size_t len, size_t repeat_count)`
**寄存器**：`rdi = dst`，`rsi = src`，`rdx = len`，`rcx = repeat_count`

```asm
global fm_memrepeat        ; 导出符号
section .text              ; 代码段
fm_memrepeat:              ; 函数入口
    test rcx, rcx          ; repeat_count 是否为 0
    jz .done               ; 为 0 则什么都不做
.outer:                    ; 外层循环：重复次数
    push rcx               ; 保存剩余重复次数（内层要用 rcx 作计数器）
    mov rcx, rdx           ; rcx = len，内层复制长度
    mov r8, rdi            ; r8 = 当前目标位置
    mov r9, rsi            ; r9 = 源起始位置
.inner:                    ; 内层循环：复制一份
    test rcx, rcx          ; 剩余长度是否为 0
    jz .inner_done         ; 为 0 则这一份复制完
    mov al, [r9]           ; 读源字节
    mov [r8], al           ; 写目标
    inc r8                 ; 目标指针后移
    inc r9                 ; 源指针后移
    dec rcx                ; 长度减 1
    jmp .inner             ; 继续复制
.inner_done:               ; 一份复制完成
    pop rcx                ; 恢复剩余重复次数
    add rdi, rdx           ; 目标指针前进 len，准备写下一份
    dec rcx                ; 重复次数减 1
    jnz .outer             ; 还没重复够则继续
.done:                     ; 结束
    ret                    ; 返回
```

**说明**：把 `src` 的 `len` 个字节重复写入 `dst` 共 `repeat_count` 次。

## fm_memreplace — `src/memreplace.asm`

**原型**：`size_t fm_memreplace(void *ptr, size_t n, int oldv, int newv)`
**寄存器**：`rdi = ptr`，`rsi = n`，`dl = oldv`，`cl = newv`

```asm
global fm_memreplace       ; 导出符号
section .text              ; 代码段
fm_memreplace:             ; 函数入口
    xor rax, rax           ; rax = 0，记录替换次数
    test rsi, rsi          ; n 是否为 0
    jz .done               ; 为 0 直接返回 0
.loop:                     ; 循环起点
    mov r8b, [rdi]         ; 取出当前字节
    cmp r8b, dl            ; 是否等于 oldv
    jne .next              ; 不等于则跳过
    mov [rdi], cl          ; 用 newv 覆盖
    inc rax                ; 替换次数加 1
.next:                     ; 处理下一个字节
    inc rdi                ; 指针后移
    dec rsi                ; 长度减 1
    jnz .loop              ; 未处理完则继续
.done:                     ; 结束
    ret                    ; 返回替换次数
```

**说明**：原地把 `oldv` 替换成 `newv`，返回替换的字节数。

## fm_memreverse — `src/memreverse.asm`

**原型**：`void *fm_memreverse(void *ptr, size_t n)`
**寄存器**：`rdi = ptr`，`rsi = n`

```asm
global fm_memreverse       ; 导出符号
section .text              ; 代码段
fm_memreverse:             ; 函数入口
    push rbx               ; 保存 rbx（后面用 bl）
    mov rax, rdi           ; 保存原始指针作为返回值
    test rsi, rsi          ; n 是否为 0
    jz .done               ; 为 0 直接返回
    lea rdx, [rdi + rsi - 1] ; rdx 指向最后一个字节
.loop:                     ; 双指针交换循环
    cmp rdi, rdx           ; 左指针是否已经越过右指针
    jae .done              ; 相遇或交叉，结束
    mov bl, [rdi]          ; bl = 左端字节
    mov cl, [rdx]          ; cl = 右端字节
    mov [rdi], cl          ; 右端字节写到左端
    mov [rdx], bl          ; 左端字节写到右端
    inc rdi                ; 左指针右移
    dec rdx                ; 右指针左移
    jmp .loop              ; 继续交换
.done:                     ; 结束
    pop rbx                ; 恢复 rbx
    ret                    ; 返回原始指针
```

**说明**：原地反转 `n` 个字节。

## fm_memrotate_left — `src/memrotate_left.asm`

**原型**：`void *fm_memrotate_left(void *ptr, size_t n, size_t k)`
**寄存器**：`rdi = ptr`，`rsi = n`，`rdx = k`

```asm
global fm_memrotate_left   ; 导出符号
section .text              ; 代码段
fm_memrotate_left:         ; 函数入口
    mov rax, rdi           ; 先保存 ptr（后面会被覆盖）
    test rsi, rsi          ; n 是否为 0
    jz .done               ; 为 0 直接返回
    mov rax, rdx           ; rax = k，准备做除法
    xor rdx, rdx           ; 清零 rdx，形成 rdx:rax 被除数
    div rsi                ; rax = k / n，rdx = k % n（余数）
    mov rcx, rdx           ; rcx = 实际需要左移的次数
    test rcx, rcx          ; 余数是否为 0
    jz .done               ; 为 0 表示移动整圈，无需操作
.outer:                    ; 外层：每次左移 1 字节
    mov r10b, [rdi]        ; 保存第一个字节
    mov r8, rdi            ; r8 = 当前读位置
    mov r9, rsi            ; r9 = n
    dec r9                 ; 需要搬运 n-1 个字节
.shift:                    ; 内层：把后面的字节依次前移
    mov dl, [r8+1]         ; 读下一个字节
    mov [r8], dl           ; 写到当前位置
    inc r8                 ; 读位置后移
    dec r9                 ; 剩余搬运数减 1
    jnz .shift             ; 未搬完则继续
    mov [rdi+rsi-1], r10b  ; 原第一个字节放到末尾
    dec rcx                ; 剩余左移次数减 1
    jnz .outer             ; 继续下一轮
.done:                     ; 结束
    mov rax, rdi           ; 返回原始指针
    ret                    ; 返回
```

**说明**：把缓冲区循环左移 `k` 字节；先对 `n` 取模，再用“逐字节左移”实现。

## fm_memrotate_right — `src/memrotate_right.asm`

**原型**：`void *fm_memrotate_right(void *ptr, size_t n, size_t k)`
**寄存器**：`rdi = ptr`，`rsi = n`，`rdx = k`

```asm
global fm_memrotate_right  ; 导出符号
section .text              ; 代码段
fm_memrotate_right:        ; 函数入口
    mov rax, rdi           ; 先保存 ptr
    test rsi, rsi          ; n 是否为 0
    jz .done               ; 为 0 直接返回
    mov rax, rdx           ; rax = k
    xor rdx, rdx           ; 清零 rdx
    div rsi                ; rdx = k % n
    mov rcx, rdx           ; rcx = 实际需要右移的次数
    test rcx, rcx          ; 余数是否为 0
    jz .done               ; 为 0 无需操作
.outer:                    ; 外层：每次右移 1 字节
    mov r10b, [rdi+rsi-1]  ; 保存最后一个字节
    mov r8, rdi            ; r8 = 目标位置
    add r8, rsi            ; r8 = ptr + n
    dec r8                 ; r8 指向最后一个字节
    mov r9, rsi            ; r9 = n
    dec r9                 ; 需要搬运 n-1 个字节
.shift:                    ; 内层：从后往前搬
    mov dl, [r8-1]         ; 读前一个字节
    mov [r8], dl           ; 写到当前位置
    dec r8                 ; 位置前移
    dec r9                 ; 剩余搬运数减 1
    jnz .shift             ; 未搬完则继续
    mov [rdi], r10b        ; 原最后一个字节放到开头
    dec rcx                ; 剩余右移次数减 1
    jnz .outer             ; 继续下一轮
.done:                     ; 结束
    mov rax, rdi           ; 返回原始指针
    ret                    ; 返回
```

**说明**：把缓冲区循环右移 `k` 字节，思路与左移对称。

## fm_memrun — `src/memrun.asm`

**原型**：`size_t fm_memrun(const void *ptr, int value, size_t n)`
**寄存器**：`rdi = ptr`，`sil = value`，`rdx = n`

```asm
global fm_memrun           ; 导出符号
section .text              ; 代码段
fm_memrun:                 ; 函数入口
    xor rax, rax           ; rax = 0，记录连续相同字节数
.loop:                     ; 循环起点
    test rdx, rdx          ; 剩余长度是否为 0
    jz .done               ; 为 0 结束
    mov cl, [rdi]          ; 取出当前字节
    cmp cl, sil            ; 是否等于 value
    jne .done              ; 不等则连续段结束
    inc rdi                ; 指针后移
    inc rax                ; 连续计数加 1
    dec rdx                ; 长度减 1
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回连续相同字节的数量
```

**说明**：统计从缓冲区开头起连续等于 `value` 的字节个数（run length）。

## fm_memstarts_with — `src/memstarts_with.asm`

**原型**：`bool fm_memstarts_with(const void *buf, size_t len, const void *prefix, size_t prefix_len)`
**寄存器**：`rdi = buf`，`rsi = len`，`rdx = prefix`，`rcx = prefix_len`

```asm
global fm_memstarts_with   ; 导出符号
section .text              ; 代码段
fm_memstarts_with:         ; 函数入口
    cmp rcx, rsi           ; prefix_len 是否大于 buf 长度
    ja .false              ; 是，不可能匹配
.loop:                     ; 循环起点
    test rcx, rcx          ; 前缀长度是否为 0
    jz .true               ; 空前缀视为匹配
    mov al, [rdi]          ; 取 buf 当前字节
    cmp al, [rdx]          ; 与前缀当前字节比较
    jne .false             ; 不同则失败
    inc rdi                ; buf 指针后移
    inc rdx                ; 前缀指针后移
    dec rcx                ; 剩余前缀长度减 1
    jmp .loop              ; 继续
.true:                     ; 匹配成功
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 匹配失败
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断 `buf` 是否以 `prefix` 开头，空前缀返回真。

## fm_memset — `src/memset.asm`

**原型**：`void *fm_memset(void *s, int c, size_t n)`
**寄存器**：`rdi = s`，`sil = c`，`rdx = n`

```asm
global fm_memset           ; 导出符号
section .text              ; 代码段
fm_memset:                 ; 函数入口
    mov rax, rdi           ; 保存原始指针作为返回值
    mov cl, sil            ; cl = 要填充的字节 c
.loop:                     ; 循环起点
    test rdx, rdx          ; n 是否为 0
    jz .done               ; 为 0 结束
    mov [rdi], cl          ; 把 c 写入当前字节
    inc rdi                ; 指针后移
    dec rdx                ; 长度减 1
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回原始指针
```

**说明**：把 `n` 个字节都设置为 `c`，返回 `s`。

## fm_memset16 — `src/memset16.asm`

**原型**：`void fm_memset16(void *ptr, uint16_t value, size_t count)`
**寄存器**：`rdi = ptr`，`si = value`，`rdx = count`

```asm
global fm_memset16         ; 导出符号
section .text              ; 代码段
fm_memset16:               ; 函数入口
    mov ax, si             ; ax = 要写入的 16 位值
.loop:                     ; 循环起点
    test rdx, rdx          ; 剩余个数是否为 0
    jz .done               ; 为 0 结束
    mov [rdi], ax          ; 写入 2 字节
    add rdi, 2             ; 指针前进 2 字节
    dec rdx                ; 个数减 1
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回（无返回值）
```

**说明**：按 16 位为单位填充，共写 `count` 个 `value`。

## fm_memset32 — `src/memset32.asm`

**原型**：`void *fm_memset32(void *buf, size_t count, uint32_t value)`
**寄存器**：`rdi = buf`，`rsi = count`，`edx = value`

```asm
global fm_memset32         ; 导出符号
section .text              ; 代码段
fm_memset32:               ; 函数入口
    mov rax, rdi           ; 保存原始指针作为返回值
    test rsi, rsi          ; count 是否为 0
    jz .done               ; 为 0 结束
.loop:                     ; 循环起点
    mov [rdi], edx         ; 写入 4 字节的 value
    add rdi, 4             ; 指针前进 4 字节
    dec rsi                ; 个数减 1
    jnz .loop              ; 未填完则继续
.done:                     ; 结束
    ret                    ; 返回原始指针
```

**说明**：注意参数顺序是 `(buf, count, value)`，不是常见的 `(buf, value, count)`。

## fm_memset64 — `src/memset64.asm`

**原型**：`void fm_memset64(void *ptr, uint64_t value, size_t count)`
**寄存器**：`rdi = ptr`，`rsi = value`，`rdx = count`

```asm
global fm_memset64         ; 导出符号
section .text              ; 代码段
fm_memset64:               ; 函数入口
    mov rax, rsi           ; rax = 要写入的 64 位值
.loop:                     ; 循环起点
    test rdx, rdx          ; 剩余个数是否为 0
    jz .done               ; 为 0 结束
    mov [rdi], rax         ; 写入 8 字节
    add rdi, 8             ; 指针前进 8 字节
    dec rdx                ; 个数减 1
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回（无返回值）
```

**说明**：按 64 位为单位填充，共写 `count` 个 `value`。

## fm_memsum — `src/memsum.asm`

**原型**：`uint64_t fm_memsum(const void *ptr, size_t n)`
**寄存器**：`rdi = ptr`，`rsi = n`

```asm
global fm_memsum           ; 导出符号
section .text              ; 代码段
fm_memsum:                 ; 函数入口
    xor rax, rax           ; rax = 0，累加和
    test rsi, rsi          ; n 是否为 0
    jz .done               ; 为 0 返回 0
.loop:                     ; 循环起点
    movzx rdx, byte [rdi]  ; 取当前字节并零扩展
    add rax, rdx           ; 累加到总和
    inc rdi                ; 指针后移
    dec rsi                ; 长度减 1
    jnz .loop              ; 未遍历完则继续
.done:                     ; 结束
    ret                    ; 返回字节总和
```

**说明**：返回所有字节的无符号和，64 位累加不会轻易溢出。

## fm_memswap — `src/memswap.asm`

**原型**：`void fm_memswap(void *a, void *b, size_t n)`
**寄存器**：`rdi = a`，`rsi = b`，`rdx = n`

```asm
global fm_memswap          ; 导出符号
section .text              ; 代码段
fm_memswap:                ; 函数入口
    push rbx               ; 保存 rbx（后面用 bl）
    test rdx, rdx          ; n 是否为 0
    jz .done               ; 为 0 直接返回
.loop:                     ; 循环起点
    mov al, [rdi]          ; al = a[i]
    mov bl, [rsi]          ; bl = b[i]
    mov [rdi], bl          ; a[i] = b[i]
    mov [rsi], al          ; b[i] = a[i]
    inc rdi                ; a 指针后移
    inc rsi                ; b 指针后移
    dec rdx                ; 剩余长度减 1
    jnz .loop              ; 未交换完则继续
.done:                     ; 结束
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
```

**说明**：逐字节交换两块各 `n` 字节的内存。

## fm_memswap_ranges — `src/memswap_ranges.asm`

**原型**：`void fm_memswap_ranges(void *a, void *b, size_t len)`
**寄存器**：`rdi = a`，`rsi = b`，`rdx = len`

```asm
global fm_memswap_ranges   ; 导出符号
section .text              ; 代码段
fm_memswap_ranges:         ; 函数入口
.loop:                     ; 循环起点
    test rdx, rdx          ; 剩余长度是否为 0
    jz .done               ; 为 0 结束
    mov al, [rdi]          ; al = a[i]
    mov cl, [rsi]          ; cl = b[i]
    mov [rdi], cl          ; a[i] = b[i]
    mov [rsi], al          ; b[i] = a[i]
    inc rdi                ; a 指针后移
    inc rsi                ; b 指针后移
    dec rdx                ; 长度减 1
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回
```

**说明**：功能与 `fm_memswap` 相同，只是不使用 `rbx`，因此无需保存寄存器。

## fm_memxor — `src/memxor.asm`

**原型**：`void fm_memxor(void *dst, const void *src, size_t n)`
**寄存器**：`rdi = dst`，`rsi = src`，`rdx = n`

```asm
global fm_memxor           ; 导出符号
section .text              ; 代码段
fm_memxor:                 ; 函数入口
.loop:                     ; 循环起点
    test rdx, rdx          ; 剩余长度是否为 0
    jz .done               ; 为 0 结束
    mov al, [rsi]          ; 从 src 取一个字节
    xor [rdi], al          ; dst 当前字节与它异或，结果写回 dst
    inc rdi                ; dst 指针后移
    inc rsi                ; src 指针后移
    dec rdx                ; 长度减 1
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回
```

**说明**：原地把 `dst` 的 `n` 个字节与 `src` 异或。

## fm_memxor_pattern — `src/memxor_pattern.asm`

**原型**：`void fm_memxor_pattern(void *dst, const void *pattern, size_t pattern_len, size_t len)`
**寄存器**：`rdi = dst`，`rsi = pattern`，`rdx = pattern_len`，`rcx = len`

```asm
global fm_memxor_pattern   ; 导出符号
section .text              ; 代码段
fm_memxor_pattern:         ; 函数入口
    push rbx               ; 保存 rbx（后面用 bl）
    xor r8, r8             ; r8 = 0，模式串下标
.loop:                     ; 循环起点
    test rcx, rcx          ; 剩余长度是否为 0
    jz .done               ; 为 0 结束
    mov al, [rdi]          ; al = dst 当前字节
    mov bl, [rsi + r8]     ; bl = pattern[r8]
    xor al, bl             ; 异或
    mov [rdi], al          ; 写回 dst
    inc rdi                ; dst 指针后移
    inc r8                 ; 模式串下标加 1
    cmp r8, rdx            ; 是否到达模式串末尾
    jne .continue          ; 未到则继续
    xor r8, r8             ; 到达末尾则回到模式串开头（循环使用）
.continue:                 ; 继续下一个字节
    dec rcx                ; 剩余长度减 1
    jmp .loop              ; 回到循环开头
.done:                     ; 结束
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
```

**说明**：用重复的 `pattern` 对 `dst` 做异或。`pattern_len` 必须大于 0；若为 0，`r8` 永远不可能等于 `rdx`，模式下标不会回绕，会越界读取 `pattern`（此实现未做保护）。

## fm_timingsafe_memcmp — `src/timingsafe_memcmp.asm`

**原型**：`int fm_timingsafe_memcmp(const void *a, const void *b, size_t n)`
**寄存器**：`rdi = a`，`rsi = b`，`rdx = n`

```asm
global fm_timingsafe_memcmp ; 导出符号
section .text              ; 代码段
fm_timingsafe_memcmp:      ; 函数入口
    push rbx               ; 保存 rbx（后面用 bl）
    xor eax, eax           ; eax = 0，累积差异位
    xor rcx, rcx           ; rcx = 0，下标 i
.loop:                     ; 循环起点
    cmp rcx, rdx           ; i 是否等于 n
    je .done               ; 比较完则结束
    mov bl, [rdi + rcx]    ; bl = a[i]
    xor bl, [rsi + rcx]    ; bl = a[i] ^ b[i]
    or  al, bl             ; 把差异位累积到 al
    inc rcx                ; i 加 1
    jmp .loop              ; 继续（不提前退出）
.done:                     ; 结束
    pop rbx                ; 恢复 rbx
    ret                    ; 返回 al：0 表示相等，非 0 表示不同
```

**说明**：恒定时间比较：无论哪里不同都完整扫描 `n` 字节，避免通过耗时泄露差异位置。

---

# 二、字符串函数（str*）

## fm_stpcpy — `src/stpcpy.asm`

**原型**：`char *fm_stpcpy(char *dst, const char *src)`
**寄存器**：`rdi = dst`，`rsi = src`

```asm
global fm_stpcpy           ; 导出符号
section .text              ; 代码段
fm_stpcpy:                 ; 函数入口
.loop:                     ; 循环起点
    mov al, [rsi]          ; 从 src 读一个字节
    mov [rdi], al          ; 写入 dst（包括结尾的 '\0'）
    inc rsi                ; src 指针后移
    inc rdi                ; dst 指针后移
    test al, al            ; 刚复制的是否为 '\0'
    jnz .loop              ; 不是则继续复制
    lea rax, [rdi-1]       ; 返回指向 dst 中结尾 '\0' 的指针
    ret                    ; 返回
```

**说明**：复制整个字符串（含结尾 `'\0'`），返回指向目标字符串结尾 `'\0'` 的指针。

## fm_strcat — `src/strcat.asm`

**原型**：`char *fm_strcat(char *dst, const char *src)`
**寄存器**：`rdi = dst`，`rsi = src`

```asm
global fm_strcat           ; 导出符号
section .text              ; 代码段
fm_strcat:                 ; 函数入口
    mov rax, rdi           ; 保存 dst 作为返回值
.find_end:                 ; 寻找 dst 末尾
    cmp byte [rdi], 0      ; 当前字符是否为 '\0'
    je .copy               ; 是，找到拼接位置
    inc rdi                ; 否则继续往后
    jmp .find_end          ; 循环
.copy:                     ; 从 dst 的 '\0' 处开始复制
    mov dl, [rsi]          ; 读 src 当前字节
    mov [rdi], dl          ; 写到 dst
    inc rdi                ; dst 指针后移
    inc rsi                ; src 指针后移
    test dl, dl            ; 是否为 '\0'
    jnz .copy              ; 不是则继续
    ret                    ; 返回 dst
```

**说明**：把 `src` 追加到 `dst` 末尾（覆盖 `dst` 原来的 `'\0'`，并在新末尾补 `'\0'`）。

## fm_strchr — `src/strchr.asm`

**原型**：`char *fm_strchr(const char *s, int c)`
**寄存器**：`rdi = s`，`sil = c`

```asm
global fm_strchr           ; 导出符号
section .text              ; 代码段
fm_strchr:                 ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取出当前字符
    cmp al, sil            ; 是否等于 c
    je .found              ; 相等则找到
    test al, al            ; 是否已经到字符串结尾
    je .notfound           ; 到结尾仍未找到
    inc rdi                ; 指针后移
    jmp .loop              ; 继续
.found:                    ; 找到
    mov rax, rdi           ; 返回该字符地址
    ret                    ; 返回
.notfound:                 ; 未找到
    xor rax, rax           ; 返回 NULL
    ret                    ; 返回
```

**说明**：查找字符 `c` 第一次出现的位置；查找 `'\0'` 时返回指向结尾的指针。

## fm_strchrnul — `src/strchrnul.asm`

**原型**：`char *fm_strchrnul(const char *s, int c)`
**寄存器**：`rdi = s`，`sil = c`

```asm
global fm_strchrnul        ; 导出符号
section .text              ; 代码段
fm_strchrnul:              ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取出当前字符
    cmp al, sil            ; 是否等于 c
    je .found              ; 相等则找到
    test al, al            ; 是否到字符串结尾
    je .found              ; 到结尾也返回当前地址
    inc rdi                ; 指针后移
    jmp .loop              ; 继续
.found:                    ; 找到 c 或到达结尾
    mov rax, rdi           ; 返回当前地址
    ret                    ; 返回
```

**说明**：与 `strchr` 类似，但找不到时返回指向结尾 `'\0'` 的指针，而不是 `NULL`。

## fm_strcmp — `src/strcmp.asm`

**原型**：`int fm_strcmp(const char *a, const char *b)`
**寄存器**：`rdi = a`，`rsi = b`

```asm
global fm_strcmp           ; 导出符号
section .text              ; 代码段
fm_strcmp:                 ; 函数入口
   push rbx                ; 保存 rbx（后面用 bl）
.loop:                     ; 循环起点
    mov al, [rdi]          ; al = *a
    mov bl, [rsi]          ; bl = *b
    cmp al, bl             ; 比较两个字符
    jne .diff              ; 不同则计算差值
    test al, al            ; 是否都是 '\0'
    je .eq                 ; 是，字符串相等
    inc rdi                ; a 指针后移
    inc rsi                ; b 指针后移
    jmp .loop              ; 继续
.eq:                       ; 相等
    xor eax, eax           ; 返回 0
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
.diff:                     ; 不同
    movzx eax, al          ; al 零扩展
    movzx ebx, bl          ; bl 零扩展
    sub eax, ebx           ; 返回字符差值
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
```

**说明**：按无符号字符比较两个字符串，返回首个不同字符的差值；相等返回 0。

## fm_strcmp_eq — `src/strcmp_eq.asm`

**原型**：`int fm_strcmp_eq(const char *a, const char *b)`
**寄存器**：`rdi = a`，`rsi = b`

```asm
global fm_strcmp_eq        ; 导出符号
section .text              ; 代码段
fm_strcmp_eq:              ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; al = *a
    cmp al, [rsi]          ; 与 *b 比较
    jne .no                ; 不同则返回 0
    test al, al            ; 是否到达共同结尾 '\0'
    jz .yes                ; 是，两串相等
    inc rdi                ; a 指针后移
    inc rsi                ; b 指针后移
    jmp .loop              ; 继续
.no:                       ; 不相等
    xor eax, eax           ; 返回 0
    ret                    ; 返回
.yes:                      ; 相等
    mov eax, 1             ; 返回 1
    ret                    ; 返回
```

**说明**：只判断两个字符串是否完全相等，返回 1/0，不计算差值。

## fm_strcmp_i — `src/strcmp_i.asm`

**原型**：`int fm_strcmp_i(const char *a, const char *b)`
**寄存器**：`rdi = a`，`rsi = b`

```asm
global fm_strcmp_i         ; 导出符号
section .text              ; 代码段
fm_strcmp_i:               ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; al = *a
    mov dl, [rsi]          ; dl = *b
    cmp al, 'A'            ; al 是否小于 'A'
    jb .a_ok               ; 是，不是大写字母
    cmp al, 'Z'            ; al 是否大于 'Z'
    ja .a_ok               ; 是，不是大写字母
    add al, 32             ; 大写字母转小写（+32）
.a_ok:                     ; al 处理完成
    cmp dl, 'A'            ; dl 是否小于 'A'
    jb .b_ok               ; 是，不是大写字母
    cmp dl, 'Z'            ; dl 是否大于 'Z'
    ja .b_ok               ; 是，不是大写字母
    add dl, 32             ; 大写字母转小写
.b_ok:                     ; dl 处理完成
    cmp al, dl             ; 比较转换后的字符
    jne .diff              ; 不同则返回差值
    test al, al            ; 是否到达结尾
    jz .eq                 ; 是，相等
    inc rdi                ; a 指针后移
    inc rsi                ; b 指针后移
    jmp .loop              ; 继续
.diff:                     ; 不同
    movsx eax, al          ; 按有符号数扩展 al
    movsx edx, dl          ; 按有符号数扩展 dl
    sub eax, edx           ; 返回差值
    ret                    ; 返回
.eq:                       ; 相等
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：ASCII 大小写不敏感比较；只把 `A–Z` 转成小写，其它字符原样比较。

## fm_strcount — `src/strcount.asm`

**原型**：`size_t fm_strcount(const char *s, int c)`
**寄存器**：`rdi = s`，`sil = c`

```asm
global fm_strcount         ; 导出符号
section .text              ; 代码段
fm_strcount:               ; 函数入口
    xor eax, eax           ; eax = 0，计数器
.loop:                     ; 循环起点
    mov cl, [rdi]          ; 取当前字符
    test cl, cl            ; 是否为 '\0'
    jz .done               ; 是，字符串结束
    cmp cl, sil            ; 是否等于 c
    jne .next              ; 不等则跳过计数
    inc rax                ; 相等，计数加 1
.next:                     ; 下一字符
    inc rdi                ; 指针后移
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回出现次数
```

**说明**：统计字符 `c` 在字符串中出现的次数（不统计结尾 `'\0'`）。

## fm_strcount_char — `src/strcount_char.asm`

**原型**：`size_t fm_strcount_char(const char *s, int c)`
**寄存器**：`rdi = s`，`sil = c`

```asm
global fm_strcount_char    ; 导出符号
section .text              ; 代码段
fm_strcount_char:          ; 函数入口
    xor rax, rax           ; rax = 0，计数器
.loop:                     ; 循环起点
    mov dl, [rdi]          ; 取当前字符
    test dl, dl            ; 是否为 '\0'
    jz .done               ; 是，结束
    cmp dl, sil            ; 是否等于 c
    jne .next              ; 不等则跳过
    inc rax                ; 计数加 1
.next:                     ; 下一字符
    inc rdi                ; 指针后移
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回计数
```

**说明**：与 `fm_strcount` 功能相同，只是用 `dl` 而不是 `cl` 暂存字符。

## fm_strcpy — `src/strcpy.asm`

**原型**：`char *fm_strcpy(char *dst, const char *src)`
**寄存器**：`rdi = dst`，`rsi = src`

```asm
global fm_strcpy           ; 导出符号
section .text              ; 代码段
fm_strcpy:                 ; 函数入口
.loop:                     ; 循环起点
    mov al, [rsi]          ; 从 src 读一个字符
    mov [rdi], al          ; 写入 dst（包括 '\0'）
    inc rsi                ; src 指针后移
    inc rdi                ; dst 指针后移
    test al, al            ; 是否复制到 '\0'
    jnz .loop              ; 不是则继续
    mov rax, rdi           ; 返回复制结束后的 rdi
    ret                    ; 返回
```

**说明**：复制整个字符串。注意：这里返回的是 `dst + strlen(src) + 1`（指向结尾 `'\0'` 之后），与标准 `strcpy` 返回 `dst` 不同。

## fm_strcspn — `src/strcspn.asm`

**原型**：`size_t fm_strcspn(const char *s, const char *reject)`
**寄存器**：`rdi = s`，`rsi = reject`

```asm
global fm_strcspn          ; 导出符号
section .text              ; 代码段
fm_strcspn:                ; 函数入口
    push rbx               ; 保存 rbx（后面用 bl）
    xor rax, rax           ; rax = 0，记录已扫描的字符数
.outer:                    ; 外层：遍历 s
    mov dl, [rdi]          ; 取 s 当前字符
    test dl, dl            ; 是否为 '\0'
    jz .done               ; 是，返回已扫描长度
    mov rcx, rsi           ; rcx 指向 reject 开头
.inner:                    ; 内层：检查当前字符是否在 reject 中
    mov bl, [rcx]          ; 取 reject 当前字符
    test bl, bl            ; reject 是否已结束
    jz .cont               ; 已结束，说明当前字符不在 reject 中
    cmp dl, bl             ; 当前字符是否等于 reject 中字符
    je .done               ; 相等，立即返回当前长度
    inc rcx                ; reject 指针后移
    jmp .inner             ; 继续检查
.cont:                     ; 当前字符不在 reject 中
    inc rdi                ; s 指针后移
    inc rax                ; 长度加 1
    jmp .outer             ; 检查下一个字符
.done:                     ; 结束
    pop rbx                ; 恢复 rbx
    ret                    ; 返回 s 开头连续“不属于 reject”的字符数
```

**说明**：返回 `s` 中第一个属于 `reject` 的字符之前的字符数。

## fm_strendswith — `src/strendswith.asm`

**原型**：`int fm_strendswith(const char *str, const char *suffix)`
**寄存器**：`rdi = str`，`rsi = suffix`

```asm
global fm_strendswith      ; 导出符号
section .text              ; 代码段
fm_strendswith:            ; 函数入口
    xor rcx, rcx           ; rcx = 0，用于计算 str 长度
.len1:                     ; 计算 str 长度
    mov al, [rdi + rcx]    ; 取 str[rcx]
    test al, al            ; 是否为 '\0'
    je .len1_done          ; 是，长度算完
    inc rcx                ; 长度加 1
    jmp .len1              ; 继续
.len1_done:                ; str 长度存入 rcx
    xor rdx, rdx           ; rdx = 0，用于计算 suffix 长度
.len2:                     ; 计算 suffix 长度
    mov al, [rsi + rdx]    ; 取 suffix[rdx]
    test al, al            ; 是否为 '\0'
    je .len2_done          ; 是，长度算完
    inc rdx                ; 长度加 1
    jmp .len2              ; 继续
.len2_done:                ; suffix 长度存入 rdx
    cmp rdx, rcx           ; suffix 是否比 str 长
    ja .no                 ; 是，不可能匹配
    sub rcx, rdx           ; rcx = strlen(str) - strlen(suffix)
    add rdi, rcx           ; rdi 移到 str 中与 suffix 对齐的位置
.loop:                     ; 比较循环
    test rdx, rdx          ; suffix 是否比较完
    je .yes                ; 是，匹配成功
    mov al, [rsi]          ; 取 suffix 当前字符
    cmp al, [rdi]          ; 与 str 对应字符比较
    jne .no                ; 不同则失败
    inc rsi                ; suffix 指针后移
    inc rdi                ; str 指针后移
    dec rdx                ; 剩余长度减 1
    jmp .loop              ; 继续
.yes:                      ; 匹配
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.no:                       ; 不匹配
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断字符串 `str` 是否以 `suffix` 结尾；空后缀返回 1。

## fm_strisalnum — `src/strisalnum.asm`

**原型**：`int fm_strisalnum(const char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strisalnum       ; 导出符号
section .text              ; 代码段
fm_strisalnum:             ; 函数入口
    mov eax, 1             ; 默认返回 1（空串也视为真）
.loop:                     ; 循环起点
    mov cl, [rdi]          ; 取当前字符
    test cl, cl            ; 是否为 '\0'
    jz .done               ; 是，检查完毕
    cmp cl, '0'            ; 是否小于 '0'
    jb .fail               ; 是，不是字母数字
    cmp cl, '9'            ; 是否 <= '9'
    jbe .next              ; 是，是数字
    cmp cl, 'A'            ; 是否小于 'A'
    jb .fail               ; 是，不是字母数字
    cmp cl, 'Z'            ; 是否 <= 'Z'
    jbe .next              ; 是，是大写字母
    cmp cl, 'a'            ; 是否小于 'a'
    jb .fail               ; 是，不是字母数字
    cmp cl, 'z'            ; 是否 <= 'z'
    jbe .next              ; 是，是小写字母
.fail:                     ; 出现非字母数字字符
    xor eax, eax           ; 返回 0
    ret                    ; 返回
.next:                     ; 当前字符合法
    inc rdi                ; 指针后移
    jmp .loop              ; 检查下一个
.done:                     ; 全部合法
    ret                    ; 返回 1
```

**说明**：判断字符串是否全部由 ASCII 字母或数字组成；空串返回 1。

## fm_strisalpha — `src/strisalpha.asm`

**原型**：`int fm_strisalpha(const char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strisalpha       ; 导出符号
section .text              ; 代码段
fm_strisalpha:             ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否为 '\0'
    jz .true               ; 是，全部检查完
    cmp al, 'A'            ; 是否小于 'A'
    jb .false              ; 是，不是字母
    cmp al, 'Z'            ; 是否 <= 'Z'
    jbe .next              ; 是，大写字母
    cmp al, 'a'            ; 是否小于 'a'
    jb .false              ; 是，不是字母
    cmp al, 'z'            ; 是否 > 'z'
    ja .false              ; 是，不是字母
.next:                     ; 当前字符是字母
    inc rdi                ; 指针后移
    jmp .loop              ; 检查下一个
.true:                     ; 全部是字母
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 出现非字母
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断字符串是否全部为 ASCII 字母；空串返回 1。

## fm_strisascii — `src/strisascii.asm`

**原型**：`int fm_strisascii(const char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strisascii       ; 导出符号
section .text              ; 代码段
fm_strisascii:             ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否为 '\0'
    jz .true               ; 是，全部检查完
    test al, 0x80          ; 最高位是否为 1
    jnz .false             ; 是，说明不是 ASCII（>= 0x80）
    inc rdi                ; 指针后移
    jmp .loop              ; 检查下一个
.true:                     ; 全部是 ASCII
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 出现非 ASCII 字节
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断字符串的每个字节是否都在 `0x00–0x7F` 范围内。

## fm_strisdigit — `src/strisdigit.asm`

**原型**：`int fm_strisdigit(const char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strisdigit       ; 导出符号
section .text              ; 代码段
fm_strisdigit:             ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否为 '\0'
    jz .true               ; 是，全部检查完
    cmp al, '0'            ; 是否小于 '0'
    jb .false              ; 是，不是数字
    cmp al, '9'            ; 是否大于 '9'
    ja .false              ; 是，不是数字
    inc rdi                ; 指针后移
    jmp .loop              ; 检查下一个
.true:                     ; 全部是数字
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 出现非数字
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断字符串是否全部由 `0–9` 组成；空串返回 1。

## fm_strisempty — `src/strisempty.asm`

**原型**：`int fm_strisempty(const char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strisempty       ; 导出符号
section .text              ; 代码段
fm_strisempty:             ; 函数入口
    mov al, [rdi]          ; 读取第一个字符
    test al, al            ; 是否为 '\0'
    jnz .no                ; 不是，字符串非空
    mov eax, 1             ; 是，返回 1
    ret                    ; 返回
.no:                       ; 非空
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断字符串是否为空串（第一个字符就是 `'\0'`）。

## fm_strislower — `src/strislower.asm`

**原型**：`int fm_strislower(const char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strislower       ; 导出符号
section .text              ; 代码段
fm_strislower:             ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否为 '\0'
    jz .true               ; 是，全部检查完
    cmp al, 'a'            ; 是否小于 'a'
    jb .false              ; 是，不是小写字母
    cmp al, 'z'            ; 是否大于 'z'
    ja .false              ; 是，不是小写字母
    inc rdi                ; 指针后移
    jmp .loop              ; 检查下一个
.true:                     ; 全部是小写字母
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 出现非小写字母
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断字符串是否全部为小写 ASCII 字母；空串返回 1。

## fm_strisprint — `src/strisprint.asm`

**原型**：`int fm_strisprint(const char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strisprint       ; 导出符号
section .text              ; 代码段
fm_strisprint:             ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否为 '\0'
    jz .true               ; 是，全部检查完
    cmp al, 0x20           ; 是否小于空格（不可打印）
    jb .false              ; 是，不可打印
    cmp al, 0x7E           ; 是否大于 '~'
    ja .false              ; 是，不可打印
    inc rdi                ; 指针后移
    jmp .loop              ; 检查下一个
.true:                     ; 全部可打印
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 出现不可打印字符
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断字符串是否全部为可打印 ASCII 字符（`0x20–0x7E`）。

## fm_strisspace — `src/strisspace.asm`

**原型**：`int fm_strisspace(const char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strisspace       ; 导出符号
section .text              ; 代码段
fm_strisspace:             ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否为 '\0'
    jz .true               ; 是，全部检查完
    cmp al, ' '            ; 是否是空格
    je .next               ; 是，继续下一个
    cmp al, 9              ; 是否是水平制表符 '\t'
    je .next               ; 是
    cmp al, 10             ; 是否是换行符 '\n'
    je .next               ; 是
    cmp al, 11             ; 是否是垂直制表符 '\v'
    je .next               ; 是
    cmp al, 12             ; 是否是换页符 '\f'
    je .next               ; 是
    cmp al, 13             ; 是否是回车符 '\r'
    jne .false             ; 不是，说明出现非空白字符
.next:                     ; 当前是空白字符
    inc rdi                ; 指针后移
    jmp .loop              ; 检查下一个
.true:                     ; 全部是空白
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 出现非空白字符
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断字符串是否全部由 C 语言标准空白字符组成；空串返回 1。

## fm_strisupper — `src/strisupper.asm`

**原型**：`int fm_strisupper(const char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strisupper       ; 导出符号
section .text              ; 代码段
fm_strisupper:             ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否为 '\0'
    jz .true               ; 是，全部检查完
    cmp al, 'A'            ; 是否小于 'A'
    jb .false              ; 是，不是大写字母
    cmp al, 'Z'            ; 是否大于 'Z'
    ja .false              ; 是，不是大写字母
    inc rdi                ; 指针后移
    jmp .loop              ; 检查下一个
.true:                     ; 全部是大写字母
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 出现非大写字母
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断字符串是否全部为大写 ASCII 字母；空串返回 1。

## fm_strisxdigit — `src/strisxdigit.asm`

**原型**：`int fm_strisxdigit(const char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strisxdigit      ; 导出符号
section .text              ; 代码段
fm_strisxdigit:            ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否为 '\0'
    jz .true               ; 是，全部检查完
    cmp al, '0'            ; 是否小于 '0'
    jb .check_alpha        ; 是，去检查 A–F
    cmp al, '9'            ; 是否 <= '9'
    jbe .next              ; 是，是十六进制数字
.check_alpha:              ; 检查大写 A–F
    cmp al, 'A'            ; 是否小于 'A'
    jb .check_lower        ; 是，去检查 a–f
    cmp al, 'F'            ; 是否 <= 'F'
    jbe .next              ; 是，是十六进制数字
.check_lower:              ; 检查小写 a–f
    cmp al, 'a'            ; 是否小于 'a'
    jb .false              ; 是，不是十六进制字符
    cmp al, 'f'            ; 是否大于 'f'
    ja .false              ; 是，不是十六进制字符
.next:                     ; 当前字符合法
    inc rdi                ; 指针后移
    jmp .loop              ; 检查下一个
.true:                     ; 全部合法
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 出现非法字符
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断字符串是否全部由十六进制字符（`0–9`、`A–F`、`a–f`）组成。

## fm_strlcat — `src/strlcat.asm`

**原型**：`size_t fm_strlcat(char *dst, const char *src, size_t size)`
**寄存器**：`rdi = dst`，`rsi = src`，`rdx = size`

```asm
global fm_strlcat          ; 导出符号
section .text              ; 代码段
fm_strlcat:                ; 函数入口
    xor rcx, rcx           ; rcx = 0，dst 的当前长度
.find_dst_len:             ; 在 size 范围内寻找 dst 的 '\0'
    cmp rcx, rdx           ; 是否已经扫描到 size
    je .dst_full           ; 是，dst 没有可用空间（未终止）
    cmp byte [rdi+rcx], 0  ; dst[rcx] 是否为 '\0'
    je .dst_found          ; 是，找到 dst 末尾
    inc rcx                ; 长度加 1
    jmp .find_dst_len      ; 继续
.dst_full:                 ; dst 在 size 内没有 '\0'
    xor r8, r8             ; r8 = 0，src 长度
.count_src1:               ; 计算 src 长度
    cmp byte [rsi+r8], 0   ; src[r8] 是否为 '\0'
    je .ret_full           ; 是，长度算完
    inc r8                 ; 长度加 1
    jmp .count_src1        ; 继续
.ret_full:                 ; dst 已满的情况
    lea rax, [rdx+r8]      ; 返回值 = size + strlen(src)（标准 strlcat 语义）
    ret                    ; 返回
.dst_found:                ; 找到 dst 末尾
    mov r8, rcx            ; r8 = dst 长度
    xor r9, r9             ; r9 = 0，src 长度
.count_src_len:            ; 计算 src 长度
    cmp byte [rsi+r9], 0   ; src[r9] 是否为 '\0'
    je .copy_start         ; 是，长度算完
    inc r9                 ; 长度加 1
    jmp .count_src_len     ; 继续
.copy_start:               ; 准备复制
    mov rax, r8            ; rax = dst 长度
    add rax, r9            ; rax = dst 长度 + src 长度（最终返回值）
    mov r10, rdx           ; r10 = size
    sub r10, r8            ; r10 = size - dst 长度（剩余空间）
    cmp r10, 1             ; 剩余空间是否 <= 1（至少要留 1 字节给 '\0'）
    jbe .ret_no_copy       ; 是，不复制
    dec r10                ; 可复制的字符数 = 剩余空间 - 1
.copy_loop:                ; 复制循环
    test r10, r10          ; 可复制字符数是否为 0
    jz .terminate          ; 是，结束复制
    mov dl, [rsi]          ; 读 src 当前字符
    test dl, dl            ; 是否为 '\0'
    jz .terminate          ; 是，src 已结束
    mov [rdi+r8], dl       ; 写到 dst 末尾之后
    inc r8                 ; dst 长度加 1
    inc rsi                ; src 指针后移
    dec r10                ; 剩余可复制数减 1
    jmp .copy_loop         ; 继续
.terminate:                ; 补结束符
    mov byte [rdi+r8], 0   ; 在新末尾写入 '\0'
.ret_no_copy:              ; 返回
    ret                    ; 返回 dst 长度 + src 长度
```

**说明**：安全的字符串拼接，最多写 `size` 字节并保证 `'\0'` 结尾；返回“原本想写入的总长度” `strlen(dst) + strlen(src)`。

## fm_strlcpy — `src/strlcpy.asm`

**原型**：`size_t fm_strlcpy(char *dst, const char *src, size_t size)`
**寄存器**：`rdi = dst`，`rsi = src`，`rdx = size`

```asm
global fm_strlcpy          ; 导出符号
section .text              ; 代码段
fm_strlcpy:                ; 函数入口
    xor rcx, rcx           ; rcx = 0，src 长度
.len:                      ; 计算 src 长度
    cmp byte [rsi+rcx], 0  ; src[rcx] 是否为 '\0'
    je .copy               ; 是，长度算完
    inc rcx                ; 长度加 1
    jmp .len               ; 继续
.copy:                     ; 开始复制
    mov rax, rcx           ; 返回值 = src 长度
    test rdx, rdx          ; size 是否为 0
    jz .done               ; 为 0，不能写任何字节
    mov r8, rdx            ; r8 = size
    dec r8                 ; 最多复制 size - 1 个字符
.loop:                     ; 复制循环
    test r8, r8            ; 可复制数是否为 0
    jz .nullterm           ; 是，转到补 '\0'
    mov cl, [rsi]          ; 读 src 当前字符
    test cl, cl            ; 是否为 '\0'
    jz .nullterm           ; 是，复制结束
    mov [rdi], cl          ; 写入 dst
    inc rdi                ; dst 指针后移
    inc rsi                ; src 指针后移
    dec r8                 ; 可复制数减 1
    jmp .loop              ; 继续
.nullterm:                 ; 截断或正常结束
    mov byte [rdi], 0      ; 补上 '\0'
.done:                     ; 结束
    ret                    ; 返回 src 的长度（无论是否截断）
```

**说明**：安全字符串复制，最多写 `size - 1` 个字符并补 `'\0'`；返回 `strlen(src)`，便于检测截断。

## fm_strlen — `src/strlen.asm`

**原型**：`size_t fm_strlen(const char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strlen           ; 导出符号
section .text              ; 代码段
fm_strlen:                 ; 函数入口
    xor rcx, rcx           ; rcx = 0，长度
.loop:                     ; 循环起点
    cmp byte [rdi+rcx], 0  ; s[rcx] 是否为 '\0'
    je .done               ; 是，长度算完
    inc rcx                ; 长度加 1
    jmp .loop              ; 继续
.done:                     ; 结束
    mov rax, rcx           ; 返回值 = 长度
    ret                    ; 返回
```

**说明**：计算以 `'\0'` 结尾的字符串长度，不含结尾 `'\0'`。

## fm_strncat — `src/strncat.asm`

**原型**：`char *fm_strncat(char *dst, const char *src, size_t n)`
**寄存器**：`rdi = dst`，`rsi = src`，`rdx = n`

```asm
global fm_strncat          ; 导出符号
section .text              ; 代码段
fm_strncat:                ; 函数入口
    mov rax, rdi           ; 保存 dst 作为返回值
.find_end:                 ; 寻找 dst 末尾
    cmp byte [rdi], 0      ; 当前字符是否为 '\0'
    je .copy               ; 是，找到拼接位置
    inc rdi                ; 指针后移
    jmp .find_end          ; 继续
.copy:                     ; 追加 src
    test rdx, rdx          ; 是否已达到 n 的上限
    jz .done               ; 是，不再复制
    mov cl, [rsi]          ; 读 src 当前字符
    test cl, cl            ; 是否为 '\0'
    jz .done               ; 是，src 结束
    mov [rdi], cl          ; 写到 dst 末尾
    inc rdi                ; dst 指针后移
    inc rsi                ; src 指针后移
    dec rdx                ; 剩余可复制数减 1
    jmp .copy              ; 继续
.done:                     ; 结束
    mov byte [rdi], 0      ; 保证新字符串以 '\0' 结尾
    ret                    ; 返回 dst
```

**说明**：把 `src` 最多 `n` 个字符追加到 `dst`，并始终补 `'\0'`。

## fm_strnchr — `src/strnchr.asm`

**原型**：`char *fm_strnchr(const char *s, int c, size_t n)`
**寄存器**：`rdi = s`，`sil = c`，`rdx = n`

```asm
global fm_strnchr          ; 导出符号
section .text              ; 代码段
fm_strnchr:                ; 函数入口
    test rdx, rdx          ; n 是否为 0
    jz .not_found          ; 为 0 直接失败
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否到字符串结尾
    jz .not_found          ; 是，停止查找
    cmp al, sil            ; 是否等于 c
    je .found              ; 相等则找到
    inc rdi                ; 指针后移
    dec rdx                ; 剩余可查字符数减 1
    jnz .loop              ; 还有额度则继续
.not_found:                ; 未找到
    xor rax, rax           ; 返回 NULL
    ret                    ; 返回
.found:                    ; 找到
    mov rax, rdi           ; 返回该字符地址
    ret                    ; 返回
```

**说明**：在最多 `n` 个字符范围内查找字符 `c`，遇到 `'\0'` 提前停止。

## fm_strncmp — `src/strncmp.asm`

**原型**：`int fm_strncmp(const char *a, const char *b, size_t n)`
**寄存器**：`rdi = a`，`rsi = b`，`rdx = n`

```asm
global fm_strncmp          ; 导出符号
section .text              ; 代码段
fm_strncmp:                ; 函数入口
    push rbx               ; 保存 rbx（后面用 bl）
    test rdx, rdx          ; n 是否为 0
    jz .eq                 ; 为 0 视为相等
.loop:                     ; 循环起点
    mov al, [rdi]          ; al = *a
    mov bl, [rsi]          ; bl = *b
    cmp al, bl             ; 比较两个字符
    jne .diff              ; 不同则算差值
    test al, al            ; 是否到达 '\0'
    je .eq                 ; 是，两个字符串都结束，相等
    inc rdi                ; a 指针后移
    inc rsi                ; b 指针后移
    dec rdx                ; 剩余可比较数减 1
    jnz .loop              ; 还有额度则继续
.eq:                       ; 相等
    xor eax, eax           ; 返回 0
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
.diff:                     ; 不同
    movzx eax, al          ; al 零扩展
    movzx ebx, bl          ; bl 零扩展
    sub eax, ebx           ; 返回字符差值
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
```

**说明**：最多比较 `n` 个字符；遇到 `'\0'` 也提前结束。

## fm_strncmp_i — `src/strncmp_i.asm`

**原型**：`int fm_strncmp_i(const char *a, const char *b, size_t n)`
**寄存器**：`rdi = a`，`rsi = b`，`rdx = n`

```asm
global fm_strncmp_i        ; 导出符号
section .text              ; 代码段
fm_strncmp_i:              ; 函数入口
    test rdx, rdx          ; n 是否为 0
    jz .yes                ; 为 0 视为相等
.loop:                     ; 循环起点
    mov al, [rdi]          ; al = *a
    mov cl, [rsi]          ; cl = *b
    ; tolower(al)          ; 下面是 al 的转小写逻辑
    cmp al, 'A'            ; al 是否小于 'A'
    jb .skip1              ; 是，不是大写字母，跳过
    cmp al, 'Z'            ; al 是否大于 'Z'
    ja .skip1              ; 是，不是大写字母，跳过
    add al, 32             ; 大写转小写
.skip1:                    ; al 处理完毕
    ; tolower(cl)          ; 下面是 cl 的转小写逻辑
    cmp cl, 'A'            ; cl 是否小于 'A'
    jb .skip2              ; 是，跳过
    cmp cl, 'Z'            ; cl 是否大于 'Z'
    ja .skip2              ; 是，跳过
    add cl, 32             ; 大写转小写
.skip2:                    ; cl 处理完毕
    cmp al, cl             ; 比较转换后的字符
    jne .no                ; 不同则返回 0
    test al, al            ; 是否到达 '\0'
    jz .yes                ; 是，相等
    inc rdi                ; a 指针后移
    inc rsi                ; b 指针后移
    dec rdx                ; 剩余可比较数减 1
    jnz .loop              ; 还有额度则继续
.yes:                      ; 相等
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.no:                       ; 不相等
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：最多比较 `n` 个字符的 ASCII 大小写不敏感比较。注意它返回布尔值 1/0，而不是像 `strncmp` 那样返回字符差值。

## fm_strncpy — `src/strncpy.asm`

**原型**：`char *fm_strncpy(char *dst, const char *src, size_t n)`
**寄存器**：`rdi = dst`，`rsi = src`，`rdx = n`

```asm
global fm_strncpy          ; 导出符号
section .text              ; 代码段
fm_strncpy:                ; 函数入口
    test rdx, rdx          ; n 是否为 0
    jz .done               ; 为 0 什么都不做
.loop:                     ; 复制循环
    mov al, [rsi]          ; 读 src 当前字符
    mov [rdi], al          ; 写入 dst
    inc rdi                ; dst 指针后移
    inc rsi                ; src 指针后移
    dec rdx                ; 剩余字节数减 1
    test al, al            ; 是否复制到了 '\0'
    jz .pad                ; 是，剩余空间需要补 0
    jnz .loop              ; 不是，继续复制
.pad:                      ; 用 '\0' 填充剩余空间
    test rdx, rdx          ; 剩余空间是否为 0
    jz .done               ; 是，结束
    mov byte [rdi], 0      ; 写入一个 '\0'
    inc rdi                ; 指针后移
    dec rdx                ; 剩余空间减 1
    jmp .pad               ; 继续填充
.done:                     ; 结束
    ret                    ; 返回 dst（rax 未改动，仍是入口时的 rdi）
```

**说明**：复制最多 `n` 个字符；若 `src` 较短，用 `'\0'` 填满剩余空间。

## fm_strnendswith — `src/strnendswith.asm`

**原型**：`int fm_strnendswith(const char *s, const char *suffix, size_t n)`
**寄存器**：`rdi = s`，`rsi = suffix`，`rdx = n`

```asm
global fm_strnendswith     ; 导出符号
section .text              ; 代码段
fm_strnendswith:           ; 函数入口
    xor rcx, rcx           ; rcx = 0，s 参与比较的长度
.len_s:                    ; 计算 s 的长度（最多 n 个字符）
    cmp rcx, rdx           ; 是否已经达到 n
    jae .len_s_done        ; 是，长度封顶为 n
    mov al, [rdi + rcx]    ; 取 s[rcx]
    test al, al            ; 是否为 '\0'
    jz .len_s_done         ; 是，长度算完
    inc rcx                ; 长度加 1
    jmp .len_s             ; 继续
.len_s_done:               ; s 的有效长度存入 rcx
    xor r8, r8             ; r8 = 0，suffix 长度
.len_suffix:               ; 计算 suffix 长度
    mov al, [rsi + r8]     ; 取 suffix[r8]
    test al, al            ; 是否为 '\0'
    jz .check              ; 是，长度算完
    inc r8                 ; 长度加 1
    jmp .len_suffix        ; 继续
.check:                    ; 边界检查
    cmp r8, rdx            ; suffix 长度是否超过 n
    ja .false              ; 是，不可能匹配
    cmp r8, rcx            ; suffix 是否比 s 长
    ja .false              ; 是，不可能匹配
    mov r9, rcx            ; r9 = s 长度
    sub r9, r8             ; r9 = s 长度 - suffix 长度
    lea rdi, [rdi + r9]    ; rdi 移到对齐位置
.compare:                  ; 比较循环
    test r8, r8            ; suffix 是否比较完
    jz .true               ; 是，匹配成功
    mov al, [rdi]          ; 取 s 对应字符
    cmp al, [rsi]          ; 与 suffix 当前字符比较
    jne .false             ; 不同则失败
    inc rdi                ; s 指针后移
    inc rsi                ; suffix 指针后移
    dec r8                 ; 剩余长度减 1
    jmp .compare           ; 继续
.true:                     ; 匹配
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 不匹配
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：在最多 `n` 个字符的范围内判断 `s` 是否以 `suffix` 结尾。

## fm_strnlen — `src/strnlen.asm`

**原型**：`size_t fm_strnlen(const char *s, size_t n)`
**寄存器**：`rdi = s`，`rsi = n`

```asm
global fm_strnlen          ; 导出符号
section .text              ; 代码段
fm_strnlen:                ; 函数入口
    xor rcx, rcx           ; rcx = 0，已扫描长度
.loop:                     ; 循环起点
    test rsi, rsi          ; 是否已达到 n 的上限
    jz .done               ; 是，返回当前长度
    cmp byte [rdi], 0      ; 当前字符是否为 '\0'
    je .done               ; 是，返回当前长度
    inc rdi                ; 指针后移
    inc rcx                ; 长度加 1
    dec rsi                ; 剩余可扫描数减 1
    jmp .loop              ; 继续
.done:                     ; 结束
    mov rax, rcx           ; 返回长度
    ret                    ; 返回
```

**说明**：最多扫描 `n` 个字符，返回字符串实际长度（不含 `'\0'`）。

## fm_strnrev — `src/strnrev.asm`

**原型**：`char *fm_strnrev(char *s, size_t n)`
**寄存器**：`rdi = s`，`rsi = n`

```asm
global fm_strnrev          ; 导出符号
section .text              ; 代码段
fm_strnrev:                ; 函数入口
    mov rax, rdi           ; 保存原始指针作为返回值
    test rsi, rsi          ; n 是否为 0
    jz .done               ; 为 0 直接返回
    lea rcx, [rdi + rsi - 1] ; rcx 指向第 n 个字节
.loop:                     ; 双指针交换循环
    cmp rdi, rcx           ; 左指针是否已经越过右指针
    jge .done              ; 是，结束
    mov al, [rdi]          ; al = 左端字节
    mov dl, [rcx]          ; dl = 右端字节
    mov [rdi], dl          ; 右端写到左端
    mov [rcx], al          ; 左端写到右端
    inc rdi                ; 左指针右移
    dec rcx                ; 右指针左移
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回
```

**说明**：原地反转前 `n` 个字节。注意：`mov al, [rdi]` 会覆盖返回指针 `rax` 的低 8 位，因此实际返回的 `rax` 并不是可靠的原始指针（实现缺陷）。

## fm_strnstartswith — `src/strnstartswith.asm`

**原型**：`int fm_strnstartswith(const char *s, const char *prefix, size_t n)`
**寄存器**：`rdi = s`，`rsi = prefix`，`rdx = n`

```asm
global fm_strnstartswith   ; 导出符号
section .text              ; 代码段
fm_strnstartswith:         ; 函数入口
    xor rcx, rcx           ; rcx = 0，prefix 长度
.len_prefix:               ; 计算 prefix 长度
    mov al, [rsi + rcx]    ; 取 prefix[rcx]
    test al, al            ; 是否为 '\0'
    jz .check              ; 是，长度算完
    inc rcx                ; 长度加 1
    jmp .len_prefix        ; 继续
.check:                    ; 边界检查
    cmp rcx, rdx           ; prefix 长度是否超过 n
    ja .false              ; 是，不可能匹配
.compare:                  ; 比较循环
    test rcx, rcx          ; prefix 是否比较完
    jz .true               ; 是，匹配成功
    mov al, [rdi]          ; 取 s 当前字符
    test al, al            ; s 是否提前结束
    jz .false              ; 是，匹配失败
    cmp al, [rsi]          ; 与 prefix 当前字符比较
    jne .false             ; 不同则失败
    inc rdi                ; s 指针后移
    inc rsi                ; prefix 指针后移
    dec rcx                ; 剩余长度减 1
    jmp .compare           ; 继续
.true:                     ; 匹配
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.false:                    ; 不匹配
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断 `s` 的前 `n` 个字符内是否以 `prefix` 开头。

## fm_strpbrk — `src/strpbrk.asm`

**原型**：`char *fm_strpbrk(const char *s, const char *accept)`
**寄存器**：`rdi = s`，`rsi = accept`

```asm
global fm_strpbrk          ; 导出符号
section .text              ; 代码段
fm_strpbrk:                ; 函数入口
    push rbx               ; 保存 rbx（后面用 bl）
.outer:                    ; 外层：遍历 s
    mov al, [rdi]          ; 取 s 当前字符
    test al, al            ; 是否为 '\0'
    jz .null               ; 是，扫描完仍未找到
    mov rcx, rsi           ; rcx 指向 accept 开头
.inner:                    ; 内层：检查是否在 accept 中
    mov bl, [rcx]          ; 取 accept 当前字符
    test bl, bl            ; accept 是否结束
    jz .next               ; 是，当前字符不在 accept 中
    cmp al, bl             ; 当前字符是否等于 accept 中字符
    je .found              ; 相等则找到
    inc rcx                ; accept 指针后移
    jmp .inner             ; 继续
.next:                     ; 当前字符不在 accept 中
    inc rdi                ; s 指针后移
    jmp .outer             ; 检查下一个字符
.found:                    ; 找到
    mov rax, rdi           ; 返回该字符地址
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
.null:                     ; 未找到
    xor rax, rax           ; 返回 NULL
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
```

**说明**：返回 `s` 中第一个属于 `accept` 字符集的字符地址；没有则返回 `NULL`。

## fm_strrchr — `src/strrchr.asm`

**原型**：`char *fm_strrchr(const char *s, int c)`
**寄存器**：`rdi = s`，`sil = c`

```asm
global fm_strrchr          ; 导出符号
section .text              ; 代码段
fm_strrchr:                ; 函数入口
    push rbx               ; 保存 rbx（后面用 bl）
    xor rax, rax           ; rax = 0，保存最后一次出现的位置
.loop:                     ; 循环起点
    mov bl, [rdi]          ; 取当前字符
    cmp bl, sil            ; 是否等于 c
    cmove rax, rdi         ; 相等则把当前地址记到 rax（覆盖之前的结果）
    test bl, bl            ; 是否到达 '\0'
    je .done               ; 是，扫描结束
    inc rdi                ; 指针后移
    jmp .loop              ; 继续
.done:                     ; 结束
    pop rbx                ; 恢复 rbx
    ret                    ; 返回最后一次出现的位置（没找到则为 NULL）
```

**说明**：查找字符最后一次出现的位置；由于循环会检查 `'\0'`，搜索 `'\0'` 时返回到结尾的指针。

## fm_strremove_char — `src/strremove_char.asm`

**原型**：`char *fm_strremove_char(char *s, int c)`
**寄存器**：`rdi = s`，`sil = c`

```asm
global fm_strremove_char   ; 导出符号
section .text              ; 代码段
fm_strremove_char:         ; 函数入口
    mov rax, rdi           ; 保存原始指针作为返回值
    mov r8b, sil           ; r8b = 要删除的字符
    mov rcx, rdi           ; rcx = 写指针，初始指向开头
.loop:                     ; 读指针循环
    mov dl, [rdi]          ; 读当前字符
    test dl, dl            ; 是否为 '\0'
    jz .finish             ; 是，字符串结束
    cmp dl, r8b            ; 是否等于要删除的字符
    je .skip               ; 是，跳过不写
    mov [rcx], dl          ; 否则写到写指针位置
    inc rcx                ; 写指针后移
.skip:                     ; 跳过当前字符
    inc rdi                ; 读指针后移
    jmp .loop              ; 继续
.finish:                   ; 结束
    mov byte [rcx], 0      ; 在新末尾补 '\0'
    ret                    ; 返回原始指针
```

**说明**：原地删除字符串中所有等于 `c` 的字符，返回原指针。

## fm_strrepeat — `src/strrepeat.asm`

**原型**：`char *fm_strrepeat(char *dst, const char *pattern, size_t count)`
**寄存器**：`rdi = dst`，`rsi = pattern`，`rdx = count`

```asm
global fm_strrepeat        ; 导出符号
section .text              ; 代码段
fm_strrepeat:              ; 函数入口
    mov rax, rdi           ; 保存 dst 作为返回值
    test rdx, rdx          ; count 是否为 0
    jz .finish             ; 是，直接补 '\0'
    mov r8b, [rsi]         ; 取 pattern 第一个字符
    test r8b, r8b          ; pattern 是否为空串
    jz .finish             ; 是，直接补 '\0'
.repeat:                   ; 外层：重复 count 次
    mov rcx, rsi           ; rcx 指向 pattern 开头
.copy:                     ; 内层：复制一份 pattern
    mov r8b, [rcx]         ; 取 pattern 当前字符
    test r8b, r8b          ; 是否为 '\0'
    jz .next               ; 是，一份复制完
    mov [rdi], r8b         ; 写到 dst
    inc rdi                ; dst 指针后移
    inc rcx                ; pattern 指针后移
    jmp .copy              ; 继续
.next:                     ; 一份复制完
    dec rdx                ; 剩余重复次数减 1
    jnz .repeat            ; 还没重复够则继续
.finish:                   ; 结束
    mov byte [rdi], 0      ; 补字符串结束符
    ret                    ; 返回 dst
```

**说明**：把 `pattern`（不含 `'\0'`）重复写入 `dst` 共 `count` 次，并在最后补 `'\0'`。

## fm_strreplace_char — `src/strreplace_char.asm`

**原型**：`void fm_strreplace_char(char *str, char old_char, char new_char)`
**寄存器**：`rdi = str`，`sil = old_char`，`dl = new_char`

```asm
global fm_strreplace_char  ; 导出符号
section .text              ; 代码段
fm_strreplace_char:        ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否为 '\0'
    jz .done               ; 是，字符串结束
    cmp al, sil            ; 是否等于 old_char
    jne .next              ; 不等则跳过
    mov [rdi], dl          ; 用 new_char 覆盖
.next:                     ; 下一字符
    inc rdi                ; 指针后移
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回（无返回值）
```

**说明**：原地把字符串中所有 `old_char` 替换成 `new_char`。

## fm_strrev — `src/strrev.asm`

**原型**：`char *fm_strrev(char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strrev           ; 导出符号
section .text              ; 代码段
fm_strrev:                 ; 函数入口
    push rbx               ; 保存 rbx（后面用 bl）
    test rdi, rdi          ; 指针是否为 NULL
    jz .done               ; 是，返回 NULL
    mov r8, rdi            ; r8 = 原始指针
    mov rsi, rdi           ; rsi 用来寻找字符串结尾
.find_end:                 ; 寻找 '\0'
    cmp byte [rsi], 0      ; 当前字符是否为 '\0'
    je .check_empty        ; 是，找到结尾
    inc rsi                ; 指针后移
    jmp .find_end          ; 继续
.check_empty:              ; 检查是否空串
    cmp rsi, rdi           ; 结尾指针是否等于开头
    je .return_original    ; 是，空串无需反转
    dec rsi                ; rsi 指向最后一个有效字符
.reverse_loop:             ; 双指针交换循环
    cmp rdi, rsi           ; 左指针是否已经越过右指针
    jge .return_original   ; 是，反转完成
    mov al, [rdi]          ; al = 左端字符
    mov bl, [rsi]          ; bl = 右端字符
    mov [rdi], bl          ; 右端写到左端
    mov [rsi], al          ; 左端写到右端
    inc rdi                ; 左指针右移
    dec rsi                ; 右指针左移
    jmp .reverse_loop      ; 继续
.return_original:          ; 返回原指针
    mov rax, r8            ; rax = 原始指针
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
.done:                     ; NULL 分支
    xor rax, rax           ; 返回 NULL
    pop rbx                ; 恢复 rbx
    ret                    ; 返回
```

**说明**：原地反转整个字符串（不含 `'\0'`），返回原指针；传入 `NULL` 返回 `NULL`。

## fm_strreverse_words — `src/strreverse_words.asm`

**原型**：`void fm_strreverse_words(char *str)`
**寄存器**：`rdi = str`

```asm
global fm_strreverse_words ; 导出符号
section .text              ; 代码段
fm_strreverse_words:       ; 函数入口
.next_word:                ; 处理下一个单词
    mov r8, rdi            ; r8 = 当前单词起点，用来寻找单词结尾
.find_end:                 ; 寻找空格或 '\0'
    mov al, [r8]           ; 取当前字符
    test al, al            ; 是否为 '\0'
    jz .reverse_last       ; 是，最后一个单词
    cmp al, ' '            ; 是否为空格
    je .reverse_word       ; 是，找到一个单词
    inc r8                 ; 指针后移
    jmp .find_end          ; 继续
.reverse_word:             ; 反转 rdi..r8-1 这一段
    mov r9, rdi            ; r9 = 左指针
    lea r10, [r8 - 1]      ; r10 = 右指针（空格前一个字符）
.rev_loop:                 ; 双指针交换
    cmp r9, r10            ; 左指针是否越过右指针
    jge .next_start        ; 是，该单词反转完
    mov al, [r9]           ; al = 左端字符
    mov dl, [r10]          ; dl = 右端字符
    mov [r9], dl           ; 右端写到左端
    mov [r10], al          ; 左端写到右端
    inc r9                 ; 左指针右移
    dec r10                ; 右指针左移
    jmp .rev_loop          ; 继续
.next_start:               ; 准备处理下一个单词
    inc r8                 ; 跳过空格
    mov rdi, r8            ; 新单词起点
    jmp .next_word         ; 继续
.reverse_last:             ; 处理最后一个单词
    mov r9, rdi            ; r9 = 左指针
    lea r10, [r8 - 1]      ; r10 = 右指针（'\0' 前一个字符）
.rev_last_loop:            ; 双指针交换
    cmp r9, r10            ; 左指针是否越过右指针
    jge .done              ; 是，结束
    mov al, [r9]           ; al = 左端字符
    mov dl, [r10]          ; dl = 右端字符
    mov [r9], dl           ; 右端写到左端
    mov [r10], al          ; 左端写到右端
    inc r9                 ; 左指针右移
    dec r10                ; 右指针左移
    jmp .rev_last_loop     ; 继续
.done:                     ; 结束
    ret                    ; 返回（无返回值）
```

**说明**：把字符串中每个以空格分隔的单词分别原地反转（不是反转单词顺序）。连续空格会产生空单词，循环会直接跳过。

## fm_strskip — `src/strskip.asm`

**原型**：`char *fm_strskip(const char *s, char c)`
**寄存器**：`rdi = s`，`sil = c`

```asm
global fm_strskip          ; 导出符号
section .text              ; 代码段
fm_strskip:                ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否为 '\0'
    jz .done               ; 是，停止
    cmp al, sil            ; 是否等于 c
    jne .done              ; 不等，停止跳过
    inc rdi                ; 相等，指针后移继续跳过
    jmp .loop              ; 循环
.done:                     ; 结束
    mov rax, rdi           ; 返回第一个不等于 c 的位置
    ret                    ; 返回
```

**说明**：跳过字符串开头连续的字符 `c`，返回第一个不同字符的地址。

## fm_strspn — `src/strspn.asm`

**原型**：`size_t fm_strspn(const char *s, const char *accept)`
**寄存器**：`rdi = s`，`rsi = accept`

```asm
global fm_strspn           ; 导出符号
section .text              ; 代码段
fm_strspn:                 ; 函数入口
    push rbx               ; 保存 rbx（后面用 bl）
    xor rax, rax           ; rax = 0，已匹配的字符数
.outer:                    ; 外层：遍历 s
    mov dl, [rdi]          ; 取 s 当前字符
    test dl, dl            ; 是否为 '\0'
    jz .done               ; 是，返回当前计数
    mov rcx, rsi           ; rcx 指向 accept 开头
.inner:                    ; 内层：检查当前字符是否在 accept 中
    mov bl, [rcx]          ; 取 accept 当前字符
    test bl, bl            ; accept 是否结束
    jz .done               ; 是，当前字符不属于 accept，停止
    cmp dl, bl             ; 当前字符是否等于 accept 中字符
    je .match              ; 是，匹配成功
    inc rcx                ; accept 指针后移
    jmp .inner             ; 继续
.match:                    ; 当前字符属于 accept
    inc rax                ; 计数加 1
    inc rdi                ; s 指针后移
    jmp .outer             ; 检查下一个字符
.done:                     ; 结束
    pop rbx                ; 恢复 rbx
    ret                    ; 返回 s 开头连续属于 accept 的字符数
```

**说明**：返回 `s` 开头连续由 `accept` 中字符组成的最长前缀长度。

## fm_strstartswith — `src/strstartswith.asm`

**原型**：`int fm_strstartswith(const char *str, const char *prefix)`
**寄存器**：`rdi = str`，`rsi = prefix`

```asm
global fm_strstartswith    ; 导出符号
section .text              ; 代码段
fm_strstartswith:          ; 函数入口
.loop:                     ; 循环起点
    mov al, [rsi]          ; 取 prefix 当前字符
    test al, al            ; 是否到达 prefix 结尾
    je .yes                ; 是，全部匹配
    cmp al, [rdi]          ; 与 str 当前字符比较
    jne .no                ; 不同则失败
    inc rsi                ; prefix 指针后移
    inc rdi                ; str 指针后移
    jmp .loop              ; 继续
.yes:                      ; 匹配
    mov eax, 1             ; 返回 1
    ret                    ; 返回
.no:                       ; 不匹配
    xor eax, eax           ; 返回 0
    ret                    ; 返回
```

**说明**：判断字符串 `str` 是否以 `prefix` 开头；有 `'\0'` 保护，不会越界读。

## fm_strstr — `src/strstr.asm`

**原型**：`char *fm_strstr(const char *haystack, const char *needle)`
**寄存器**：`rdi = haystack`，`rsi = needle`

```asm
global fm_strstr           ; 导出符号
section .text              ; 代码段
fm_strstr:                 ; 函数入口
    mov rax, rdi           ; 先保存 haystack（后面分支会重新赋值）
    cmp byte [rsi], 0      ; needle 是否为空串
    je .found              ; 是，直接视为在开头找到
.outer:                    ; 外层：尝试每个起点
    mov r8, rdi            ; r8 = haystack 当前起点
    mov r9, rsi            ; r9 = needle 开头
.inner:                    ; 内层：逐个字符比较
    mov al, [r8]           ; al = haystack 当前字符
    mov dl, [r9]           ; dl = needle 当前字符
    test dl, dl            ; needle 是否比较完
    jz .found              ; 是，匹配成功
    test al, al            ; haystack 是否提前结束
    jz .not_found          ; 是，不可能再匹配
    cmp al, dl             ; 两个字符是否相同
    jne .next              ; 不同则换下一个起点
    inc r8                 ; haystack 指针后移
    inc r9                 ; needle 指针后移
    jmp .inner             ; 继续比较
.next:                     ; 当前起点匹配失败
    inc rdi                ; 起点后移
    jmp .outer             ; 重新尝试
.found:                    ; 匹配成功
    mov rax, rdi           ; 返回 haystack 中的匹配地址
    ret                    ; 返回
.not_found:                ; 未找到
    xor eax, eax           ; 返回 NULL
    ret                    ; 返回
```

**说明**：朴素字符串子串查找，返回第一次出现 `needle` 的地址；空 `needle` 返回 `haystack`。

## fm_strstrip_left — `src/strstrip_left.asm`

**原型**：`char *fm_strstrip_left(char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strstrip_left    ; 导出符号
section .text              ; 代码段
fm_strstrip_left:          ; 函数入口
.loop:                     ; 循环起点
    mov al, [rdi]          ; 取当前字符
    cmp al, ' '            ; 是否是空格
    je .advance            ; 是，跳过
    cmp al, 9              ; 是否是 '\t'
    je .advance            ; 是，跳过
    cmp al, 10             ; 是否是 '\n'
    je .advance            ; 是，跳过
    cmp al, 13             ; 是否是 '\r'
    je .advance            ; 是，跳过
    mov rax, rdi           ; 返回第一个非空白字符的地址
    ret                    ; 返回
.advance:                  ; 跳过当前空白字符
    inc rdi                ; 指针后移
    jmp .loop              ; 继续
```

**说明**：去除字符串左侧的空格、`\t`、`\n`、`\r`，返回新的起始地址（不修改内容）。

## fm_strstrip_right — `src/strstrip_right.asm`

**原型**：`char *fm_strstrip_right(char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strstrip_right   ; 导出符号
section .text              ; 代码段
fm_strstrip_right:         ; 函数入口
    mov rax, rdi           ; 保存原始指针作为返回值
    mov rcx, rdi           ; rcx 用来寻找字符串结尾
.find_end:                 ; 寻找 '\0'
    cmp byte [rcx], 0      ; 当前字符是否为 '\0'
    je .check              ; 是，找到结尾
    inc rcx                ; 指针后移
    jmp .find_end          ; 继续
.check:                    ; 定位最后一个有效字符
    dec rcx                ; rcx 指向 '\0' 前一个字符
.loop:                     ; 从后往前删除空白
    cmp rcx, rdi           ; 是否已经退到字符串开头之前
    jb .done               ; 是，结束
    mov dl, [rcx]          ; 取当前字符
    cmp dl, ' '            ; 是否是空格
    je .zero               ; 是，删除
    cmp dl, 9              ; 是否是 '\t'
    je .zero               ; 是，删除
    cmp dl, 10             ; 是否是 '\n'
    je .zero               ; 是，删除
    cmp dl, 13             ; 是否是 '\r'
    je .zero               ; 是，删除
    jmp .done              ; 不是空白，停止
.zero:                     ; 删除当前空白字符
    mov byte [rcx], 0      ; 原地写成 '\0'
    dec rcx                ; 继续检查前一个字符
    jmp .loop              ; 循环
.done:                     ; 结束
    ret                    ; 返回原始指针
```

**说明**：原地删除字符串右侧的空格、`\t`、`\n`、`\r`，返回原指针。

## fm_strswapcase — `src/strswapcase.asm`

**原型**：`char *fm_strswapcase(char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strswapcase      ; 导出符号
section .text              ; 代码段
fm_strswapcase:            ; 函数入口
    mov rax, rdi           ; 保存原始指针作为返回值
.loop:                     ; 循环起点
    mov cl, [rdi]          ; 取当前字符
    test cl, cl            ; 是否为 '\0'
    jz .done               ; 是，结束
    cmp cl, 'a'            ; 是否小于 'a'
    jb .check_upper        ; 是，去检查是否为大写
    cmp cl, 'z'            ; 是否大于 'z'
    ja .check_upper        ; 是，去检查是否为大写
    sub byte [rdi], 32     ; 小写转大写
    jmp .next              ; 下一个字符
.check_upper:              ; 检查大写字母
    cmp cl, 'A'            ; 是否小于 'A'
    jb .next               ; 是，非字母，跳过
    cmp cl, 'Z'            ; 是否大于 'Z'
    ja .next               ; 是，非字母，跳过
    add byte [rdi], 32     ; 大写转小写
.next:                     ; 下一字符
    inc rdi                ; 指针后移
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回原始指针
```

**说明**：原地交换字符串中字母的大小写，非字母不变。

## fm_strtolower — `src/strtolower.asm`

**原型**：`char *fm_strtolower(char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strtolower       ; 导出符号
section .text              ; 代码段
fm_strtolower:             ; 函数入口
    mov rax, rdi           ; 保存原始指针作为返回值
.loop:                     ; 循环起点
    mov dl, [rdi]          ; 取当前字符
    test dl, dl            ; 是否为 '\0'
    jz .done               ; 是，结束
    cmp dl, 'A'            ; 是否小于 'A'
    jb .next               ; 是，非大写字母，跳过
    cmp dl, 'Z'            ; 是否大于 'Z'
    ja .next               ; 是，非大写字母，跳过
    add byte [rdi], 32     ; 大写转小写
.next:                     ; 下一字符
    inc rdi                ; 指针后移
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回原始指针
```

**说明**：原地把字符串中的大写字母转成小写。

## fm_strtoupper — `src/strtoupper.asm`

**原型**：`char *fm_strtoupper(char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strtoupper       ; 导出符号
section .text              ; 代码段
fm_strtoupper:             ; 函数入口
    mov rax, rdi           ; 保存原始指针作为返回值
.loop:                     ; 循环起点
    mov dl, [rdi]          ; 取当前字符
    test dl, dl            ; 是否为 '\0'
    jz .done               ; 是，结束
    cmp dl, 'a'            ; 是否小于 'a'
    jb .next               ; 是，非小写字母，跳过
    cmp dl, 'z'            ; 是否大于 'z'
    ja .next               ; 是，非小写字母，跳过
    sub byte [rdi], 32     ; 小写转大写
.next:                     ; 下一字符
    inc rdi                ; 指针后移
    jmp .loop              ; 继续
.done:                     ; 结束
    ret                    ; 返回原始指针
```

**说明**：原地把字符串中的小写字母转成大写。

## fm_strtrim — `src/strtrim.asm`

**原型**：`char *fm_strtrim(char *s)`
**寄存器**：`rdi = s`

```asm
global fm_strtrim          ; 导出符号
section .text              ; 代码段
fm_strtrim:                ; 函数入口
    mov rax, rdi           ; rax = 当前左边界（也是最终返回值）
; skip leading spaces      ; 注释：跳过左侧空白
.lskip:                    ; 左侧修剪循环
    mov cl, [rax]          ; 取左边界字符
    test cl, cl            ; 是否为 '\0'
    jz .done               ; 是，空串，直接返回
    cmp cl, 32             ; 是否 <= 32（所有控制字符和空格）
    jbe .inc_l             ; 是，跳过该字符
    jmp .find_end          ; 否，左侧修剪完成
.inc_l:                    ; 跳过一个左侧空白
    inc rax                ; 左边界右移
    jmp .lskip             ; 继续
.find_end:                 ; 寻找字符串结尾
    mov rdx, rax           ; rdx 从当前左边界开始扫描
.scan:                     ; 扫描循环
    mov cl, [rdx]          ; 取当前字符
    test cl, cl            ; 是否为 '\0'
    jz .back               ; 是，扫描到结尾
    inc rdx                ; 指针后移
    jmp .scan              ; 继续
.back:                     ; 回退到最后一个有效字符
    dec rdx                ; rdx 指向 '\0' 前一个字符
.rtrim:                    ; 右侧修剪循环
    cmp rdx, rax           ; 是否已经退到左边界之前
    jb .done               ; 是，结束
    mov cl, [rdx]          ; 取当前字符
    cmp cl, 32             ; 是否 > 32（可打印/非空白）
    ja .done               ; 是，右侧修剪完成
    mov byte [rdx], 0      ; 否则原地写成 '\0'
    dec rdx                ; 继续检查前一个字符
    jmp .rtrim             ; 循环
.done:                     ; 结束
    ret                    ; 返回修剪后的起始地址
```

**说明**：原地去掉字符串首尾所有 ASCII 值 `<= 32` 的字符（空格与控制字符），返回修剪后的起始地址。

## fm_strtruncate — `src/strtruncate.asm`

**原型**：`void fm_strtruncate(char *str, size_t n)`
**寄存器**：`rdi = str`，`rsi = n`

```asm
global fm_strtruncate      ; 导出符号
section .text              ; 代码段
fm_strtruncate:            ; 函数入口
.loop:                     ; 循环起点
    test rsi, rsi          ; 是否已经前进了 n 个字符
    jz .done               ; 是，截断
    mov al, [rdi]          ; 取当前字符
    test al, al            ; 是否提前遇到 '\0'
    jz .done               ; 是，无需截断
    inc rdi                ; 指针后移
    dec rsi                ; 剩余可前进数减 1
    jmp .loop              ; 继续
.done:                     ; 结束
    mov byte [rdi], 0      ; 在截断位置写入 '\0'
    ret                    ; 返回（无返回值）
```

**说明**：保留字符串前 `n` 个字符，在第 `n` 个字符处写入 `'\0'` 截断。

---

# 三、工具函数

## fm_align_up — `src/align_up.asm`

**原型**：`size_t fm_align_up(size_t value, size_t align)`
**寄存器**：`rdi = value`，`rsi = align`

```asm
global fm_align_up         ; 导出符号
section .text              ; 代码段
fm_align_up:               ; 函数入口
    dec rsi                ; rsi = align - 1
    add rdi, rsi           ; value += align - 1
    not rsi                ; rsi = ~(align - 1)
    and rdi, rsi           ; 清掉低位，等价于向上取整到 align 的倍数
    mov rax, rdi           ; 返回值 = 对齐后的值
    ret                    ; 返回
```

**说明**：把 `value` 向上对齐到 `align` 的倍数。要求 `align` 是 2 的幂且不为 0，否则位掩码技巧不成立。

---

# 四、阅读代码时值得注意的实现细节

下面几点不是语法问题，而是这些实现与常见 C 标准库语义的差异，阅读和调用时需要留意：

| 位置 | 现象 |
| --- | --- |
| `fm_strcpy` | 返回的是复制结束后的 `rdi`（指向结尾 `'\0'` 之后），不是 `dst` 起始地址。 |
| `fm_strnrev` | 用 `al` 暂存交换字符，覆盖了保存返回值的 `rax` 低 8 位，返回值不可靠。 |
| `fm_strncmp_i` | 返回 1/0 布尔值，而 `fm_strncmp` 返回字符差值。 |
| `fm_strcmp_i` | 只把 `A–Z` 转小写，非 ASCII 字符不做大小写折叠。 |
| `fm_memcasecmp` | 用 `or 0x20` 做大小写折叠，会影响非字母字节，但双方变换一致仍可判等。 |
| `fm_memxor_pattern` | 未检查 `pattern_len == 0`；此时模式下标不会回绕，会越界读取 `pattern`。 |
| `fm_memset32` | 参数顺序是 `(buf, count, value)`，与 `memset` 的 `(buf, value, count)` 不同。 |
| `fm_memrotate_*` | 用逐字节移动实现，复杂度为 `O(n * (k mod n))`，适合小数据。 |
| `fm_strstrip_*` | 只把空格、`\t`、`\n`、`\r` 视为空白；`fm_strtrim` 则把所有 `<= 32` 的字节都视为空白。 |
| 所有 `fm_stris*` | 空字符串一律返回 1（逻辑上的“全称判断”为真）。 |

全文覆盖 `src/` 下 100 个 `.asm` 文件中的全部指令行、标签和段声明（重复的作者注释与 `.note.GNU-stack` 已在开头统一说明）。

