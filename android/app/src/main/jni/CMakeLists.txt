cmake_minimum_required(VERSION 3.22.1)
project(polylife_science C)
add_library(polylife_science SHARED science.c quickjs/quickjs.c quickjs/dtoa.c
    quickjs/libregexp.c quickjs/libunicode.c quickjs/cutils.c)
target_compile_definitions(polylife_science PRIVATE _GNU_SOURCE CONFIG_VERSION="2026-06-04")
target_compile_options(polylife_science PRIVATE -O2 -fvisibility=hidden)
target_link_libraries(polylife_science PRIVATE m atomic)
