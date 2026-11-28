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

add_library(fastmem STATIC ${FASTMEM_ASM_SOURCES})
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
