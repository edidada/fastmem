# FreeBSD 15.1 构建与运行记录

- 日期：2026-12-10
- 测试机：FreeBSD 15.1-RELEASE amd64（VM111，4 vCPU / 8 GiB）
- 工具链：cmake 3.31.12、clang 19.1.7、nasm 2.16.03
- 分支：`freebsd`（基于 `edidada/main`）

## 结论

CMake 构建成功，`ctest` **2/2 通过**。

## 构建记录

```sh
cmake -S . -B build-freebsd -DCMAKE_BUILD_TYPE=Release
cmake --build build-freebsd -j4
```

- CMake 自动找到 NASM，构建 `fastmem` 静态库、测试与基准程序。
- 只有 `cc: warning: argument unused during compilation: '-no-pie'` 这类无害警告。

## 运行记录

```text
1/2 Test #1: fastmem_tests ....................   Passed
2/2 Test #2: fastmem_simd_tests ...............   Passed
100% tests passed, 0 tests failed out of 2
```

## 说明

- 未运行 `fastmem_bench` 的性能对比；只验证了功能测试。