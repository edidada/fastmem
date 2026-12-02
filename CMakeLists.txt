cmake_minimum_required(VERSION 3.16)

# Linux 上 CMake 给 NASM 的默认输出格式是 elf（32 位），这里显式改成 elf64，
# 否则 32 位目标文件会被塞进 64 位链接流程。必须在 enable_language 之前设置。
if(UNIX AND NOT APPLE)
  set(CMAKE_ASM_NASM_OBJECT_FORMAT elf64 CACHE STRING "NASM object format")
endif()

project(fastmem VERSION 0.1.0 LANGUAGES C)

enable_language(ASM_NASM)

file(GLOB FASTMEM_ASM_SOURCES CONFIGURE_DEPENDS
     "${CMAKE_CURRENT_SOURCE_DIR}/src/*.asm")
# 运行期 SIMD 分派层用 C 写（__builtin_cpu_supports 只在 GCC/Clang 里好调）
file(GLOB FASTMEM_C_SOURCES CONFIGURE_DEPENDS
     "${CMAKE_CURRENT_SOURCE_DIR}/src/*.c")

add_library(fastmem STATIC ${FASTMEM_ASM_SOURCES} ${FASTMEM_C_SOURCES})
set_target_properties(fastmem PROPERTIES
                      OUTPUT_NAME fastmem
                      POSITION_INDEPENDENT_CODE OFF)
target_include_directories(fastmem PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_compile_definitions(fastmem INTERFACE FASTMEM_CMAKE_BUILD=1)

option(FASTMEM_BUILD_TESTS "Build the fastmem unit tests" ON)

if(FASTMEM_BUILD_TESTS)
  enable_testing()

  add_executable(fastmem_tests "${CMAKE_CURRENT_SOURCE_DIR}/tests/test_fastmem.c")
  set_target_properties(fastmem_tests PROPERTIES POSITION_INDEPENDENT_CODE OFF)
  target_link_libraries(fastmem_tests PRIVATE fastmem)

  # 汇编目标文件不是 PIC，可执行文件按非 PIE 链接
  if(UNIX AND NOT APPLE)
    target_link_options(fastmem_tests PRIVATE -no-pie)
  endif()

  add_test(NAME fastmem_tests COMMAND fastmem_tests)
endif()

option(FASTMEM_BUILD_BENCH "Build the throughput bench" ON)

if(FASTMEM_BUILD_BENCH)
  # 吞吐基准（bench/bench_fastmem.c），输出 CSV 供 bench/check_baseline.py 比对
  # bench/ab/*.asm 是 64B 展开前的 32B 版本，只用于同机 A/B，不进静态库
  file(GLOB FASTMEM_BENCH_AB CONFIGURE_DEPENDS
       "${CMAKE_CURRENT_SOURCE_DIR}/bench/ab/*.asm")
  add_executable(fastmem_bench "${CMAKE_CURRENT_SOURCE_DIR}/bench/bench_fastmem.c"
                               ${FASTMEM_BENCH_AB})
  set_target_properties(fastmem_bench PROPERTIES POSITION_INDEPENDENT_CODE OFF)
  target_link_libraries(fastmem_bench PRIVATE fastmem)

  if(UNIX AND NOT APPLE)
    target_link_options(fastmem_bench PRIVATE -no-pie)
  endif()
endif()

option(FASTMEM_BUILD_SIMD_EXAMPLES "Build examples/simd (SSE2/AVX2 示例)" ON)

if(FASTMEM_BUILD_SIMD_EXAMPLES)
  # docs/simd-optimization.md 中的示例代码在这里汇编、链接并跑对比测试
  add_library(fastmem_simd_examples STATIC
    "${CMAKE_CURRENT_SOURCE_DIR}/examples/simd/strlen_sse2.asm"
    "${CMAKE_CURRENT_SOURCE_DIR}/examples/simd/strlen_avx2.asm"
    "${CMAKE_CURRENT_SOURCE_DIR}/examples/simd/memcpy_sse2.asm"
    "${CMAKE_CURRENT_SOURCE_DIR}/examples/simd/memcpy_avx2.asm"
    "${CMAKE_CURRENT_SOURCE_DIR}/examples/simd/memset_sse2.asm"
    "${CMAKE_CURRENT_SOURCE_DIR}/examples/simd/memcmp_sse2.asm")
  set_target_properties(fastmem_simd_examples PROPERTIES
                        POSITION_INDEPENDENT_CODE OFF)

  add_executable(fastmem_simd_tests "${CMAKE_CURRENT_SOURCE_DIR}/examples/simd/test_simd.c")
  set_target_properties(fastmem_simd_tests PROPERTIES POSITION_INDEPENDENT_CODE OFF)
  target_include_directories(fastmem_simd_tests PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/include")
  target_link_libraries(fastmem_simd_tests PRIVATE fastmem fastmem_simd_examples)

  if(UNIX AND NOT APPLE)
    target_link_options(fastmem_simd_tests PRIVATE -no-pie)
  endif()

  if(FASTMEM_BUILD_TESTS)
    add_test(NAME fastmem_simd_tests COMMAND fastmem_simd_tests)
  endif()
endif()
