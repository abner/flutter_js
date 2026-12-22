cmake_minimum_required(VERSION 3.13)
project(fastdev_quickjs_runtime C CXX)

file(STRINGS "${CMAKE_CURRENT_SOURCE_DIR}/src/main/c/quickjs/VERSION" QUICKJS_VERSION)

add_library(fastdev_quickjs_runtime SHARED
    src/main/c/quickjs_runtime.cpp
    src/main/c/quickjs/cutils.c
    src/main/c/quickjs/dtoa.c
    src/main/c/quickjs/libregexp.c
    src/main/c/quickjs/libunicode.c
    src/main/c/quickjs/quickjs.c
)

# No include path to src/main/c/quickjs: its VERSION file shadows the C++ <version> header on case-insensitive file systems.
set_target_properties(fastdev_quickjs_runtime PROPERTIES CXX_STANDARD 17)
target_compile_definitions(fastdev_quickjs_runtime PRIVATE
    CONFIG_VERSION="${QUICKJS_VERSION}"
    _GNU_SOURCE
)
target_compile_options(fastdev_quickjs_runtime PRIVATE -O2 -funsigned-char -Wno-everything)

find_library(log-lib log)
target_link_libraries(fastdev_quickjs_runtime ${log-lib} m)

# Google Play requires 16 KB page alignment for apps that target Android 15+.
target_link_options(fastdev_quickjs_runtime PRIVATE "-Wl,-z,max-page-size=16384")
