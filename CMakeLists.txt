cmake_minimum_required(VERSION 3.5...3.29)
option(DUCKDB_WASM_EXTENSION "Whether compiling for Wasm target" OFF)

if(APPLE)
    set(PLATFORM "apple")
elseif(DUCKDB_WASM_EXTENSION)
    set(PLATFORM "linux.wasm")
elseif(UNIX)
    set(PLATFORM "linux")
else()
    set(PLATFORM "win32")
endif()

###
# Configuration
###
if(NOT DEFINED EXTENSION_NAME)
    message(FATAL_ERROR "DuckDB extension name is required")
endif()
if (DEFINED TARGET_DUCKDB_VERSION_MAJOR)
    add_definitions(-DDUCKDB_EXTENSION_API_VERSION_MAJOR=${TARGET_DUCKDB_VERSION_MAJOR})
endif()
if (DEFINED TARGET_DUCKDB_VERSION_MINOR)
    add_definitions(-DDUCKDB_EXTENSION_API_VERSION_MINOR=${TARGET_DUCKDB_VERSION_MINOR})
endif()
if (DEFINED TARGET_DUCKDB_VERSION_PATCH)
    add_definitions(-DDUCKDB_EXTENSION_API_VERSION_PATCH=${TARGET_DUCKDB_VERSION_PATCH})
endif()

add_definitions(-DDUCKDB_EXTENSION_NAME=${EXTENSION_NAME} -DDUCKDB_BUILD_LOADABLE_EXTENSION)

if (DEFINED DUCKDB_EXTENSION_API_VERSION_UNSTABLE)
    add_definitions(-DDUCKDB_EXTENSION_API_VERSION_UNSTABLE=${DUCKDB_EXTENSION_API_VERSION_UNSTABLE})
endif()

find_program(MAKE_EXE NAMES gmake mingw32-make make REQUIRED)

if(WIN32)
    find_program(SH_EXE sh.exe)
    if(SH_EXE)
        set(EC_MSYS_FLAG MSYSCON=y)
    else()
        set(EC_MSYS_FLAG "")
    endif()

    set(WIN32_EXTRA_CFLAGS "-D_X86INTRIN_H_INCLUDED -D_IMMINTRIN_H_INCLUDED -I${CMAKE_BINARY_DIR}")

    if(NOT MINGW)
        # C sources files transpiled from eC must be compiled with GCC or Clang as they use C99 + gnu11 extensions
        set(EC_MAKE_FLAGS
            ${EC_MSYS_FLAG}
            V=1
            CC=x86_64-w64-mingw32-gcc
            CPP=x86_64-w64-mingw32-gcc
            LD=x86_64-w64-mingw32-gcc
            "EXTRA_CFLAGS=${WIN32_EXTRA_CFLAGS}"
        )
    else()
        set(EC_MAKE_FLAGS
            ${EC_MSYS_FLAG}
            V=1
            "EXTRA_CFLAGS=${WIN32_EXTRA_CFLAGS}"
        )
    endif()
else()
    set(EC_MAKE_FLAGS DISABLE_MEMMGR=y USE_ATOMICS=y)
endif()

if(DEFINED ENV{CMAKE_BUILD_PARALLEL_LEVEL} AND NOT "$ENV{CMAKE_BUILD_PARALLEL_LEVEL}" STREQUAL "")
    set(N_JOBS "$ENV{CMAKE_BUILD_PARALLEL_LEVEL}")
else()
    include(ProcessorCount)
    ProcessorCount(N_JOBS)
    if(N_JOBS EQUAL 0)
        set(N_JOBS 4)
    endif()
endif()

###
# Build
###
project(${EXTENSION_NAME} LANGUAGES C)

# Create Extension library
if(NOT DEFINED DGGAL_DIR)
    if(DEFINED ENV{DGGAL_DIR})
        file(TO_CMAKE_PATH "$ENV{DGGAL_DIR}" DGGAL_DIR)
    else()
        set(DGGAL_DIR "${CMAKE_CURRENT_SOURCE_DIR}/dggal")
    endif()
endif()

if(NOT DEFINED EC_DIR)
    if(DEFINED ENV{EC_DIR})
        file(TO_CMAKE_PATH "$ENV{EC_DIR}" EC_DIR)
    else()
        set(EC_DIR "${CMAKE_CURRENT_SOURCE_DIR}/eC")
    endif()
endif()

if(NOT DEFINED ECSQLITE_DIR)
    if(DEFINED ENV{ECSQLITE_DIR})
        file(TO_CMAKE_PATH "$ENV{ECSQLITE_DIR}" ECSQLITE_DIR)
    else()
        set(ECSQLITE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/sqlite")
    endif()
endif()

if(WIN32)
   # MinGW winbase.h contains a duplicate typedef which eC compiler does not support
    if(MINGW)
        set(ACTIVE_MINGW_GCC "${CMAKE_C_COMPILER}")
    else()
        find_program(ACTIVE_MINGW_GCC x86_64-w64-mingw32-gcc)
    endif()
    file(WRITE "${CMAKE_BINARY_DIR}/find_winbase.c" "#include <winbase.h>\n")
    execute_process(
        COMMAND "${ACTIVE_MINGW_GCC}" -E "${CMAKE_BINARY_DIR}/find_winbase.c"
        OUTPUT_VARIABLE PREPROC_OUT
    )
    string(REGEX MATCH "\"([^\"]*winbase\\.h)\"" _ "${PREPROC_OUT}")
    set(ORIG_WINBASE "${CMAKE_MATCH_1}")
    file(READ "${ORIG_WINBASE}" WB)
    string(REGEX REPLACE "(typedef VOID WINAPI BAD_MEMORY_CALLBACK_ROUTINE[^\n]+\n[^\n]+)" "#ifndef _MEMORYAPI_H_\n\\1\n#endif" WB "${WB}")
    file(WRITE "${CMAKE_BINARY_DIR}/winbase.h" "${WB}")
endif()

if(DUCKDB_WASM_EXTENSION)
    # WASM builds of eC libraries requires eC compiler 32-bit multilib binaries on host platform
    if(DEFINED ENV{CI} AND EXISTS "/etc/os-release" AND NOT EXISTS "/usr/include/gnu/stubs-32.h")
        file(READ "/etc/os-release" OS_RELEASE_CONTENT)
        if(OS_RELEASE_CONTENT MATCHES "ID=ubuntu|ID=debian|ID_LIKE=.*debian")
            find_program(SUDO_EXE sudo)
            if(SUDO_EXE)
                execute_process(COMMAND ${SUDO_EXE} env DEBIAN_FRONTEND=noninteractive apt-get update)
                execute_process(COMMAND ${SUDO_EXE} env DEBIAN_FRONTEND=noninteractive apt-get install -y gcc-multilib lib32z1-dev)
            else()
                execute_process(COMMAND env DEBIAN_FRONTEND=noninteractive apt-get update)
                execute_process(COMMAND env DEBIAN_FRONTEND=noninteractive apt-get install -y gcc-multilib lib32z1-dev)
            endif()
        endif()
    endif()

   # These resolve issues preventing the WASM extension to load
   if(DUCKDB_WASM_EXTENSION)
       find_program(EMCC_BIN emcc REQUIRED)
       find_program(EMCONFIG_BIN em-config REQUIRED)
       get_filename_component(EMCC_REAL "${EMCC_BIN}" REALPATH)
       get_filename_component(EMSCRIPTEN_ROOT "${EMCC_REAL}" DIRECTORY)

       # Force Emscripten's linker to build the PIC compiler-rt / clang_rt builtins archive into EM_CACHE
       file(WRITE "${CMAKE_BINARY_DIR}/_dummy_rt.c"
           "volatile long double x = 1.5L;\n"
           "int main(void) { return (int)(double)x; }\n"
       )
       execute_process(
           COMMAND "${EMCC_BIN}" -fPIC "${CMAKE_BINARY_DIR}/_dummy_rt.c" -o "${CMAKE_BINARY_DIR}/_dummy_rt.js"
           RESULT_VARIABLE EMCC_DUMMY_RES
       )
       if(NOT EMCC_DUMMY_RES EQUAL 0)
           message(FATAL_ERROR "emcc dummy link failed with exit code ${EMCC_DUMMY_RES}")
       endif()

       execute_process(
           COMMAND "${EMCONFIG_BIN}" CACHE
           OUTPUT_VARIABLE EM_CACHE_DIR
           OUTPUT_STRIP_TRAILING_WHITESPACE
       )
       file(GLOB_RECURSE COMPILER_RT_CANDIDATES
           "${EM_CACHE_DIR}/*compiler_rt*.a"
           "${EM_CACHE_DIR}/*clang_rt.builtins*.a"
       )
       # Prefer the PIC variant when both pic/ and non-pic exist
       set(COMPILER_RT_LIB "")
       foreach(cand IN LISTS COMPILER_RT_CANDIDATES)
           if(cand MATCHES "/pic/")
               set(COMPILER_RT_LIB "${cand}")
               break()
           endif()
       endforeach()
       if(COMPILER_RT_LIB STREQUAL "" AND COMPILER_RT_CANDIDATES)
           list(GET COMPILER_RT_CANDIDATES 0 COMPILER_RT_LIB)
       endif()
       if(COMPILER_RT_LIB STREQUAL "")
           message(FATAL_ERROR "No compiler-rt / clang_rt.builtins archive found under ${EM_CACHE_DIR}")
       endif()
       set(EXTRA_WASM_LIBS "ADDLIB ${COMPILER_RT_LIB}\n")

       execute_process(
           COMMAND "${EMSCRIPTEN_ROOT}/emcc" -dumpversion
           OUTPUT_VARIABLE EMCC_VERSION
           OUTPUT_STRIP_TRAILING_WHITESPACE
       )
       # Work around 64-bit time_t/off_t ABI mismatch when building locally with Emscripten 4.0+ against DuckDB-WASM 3.1.x
       if(EMCC_VERSION VERSION_GREATER_EQUAL "4.0")
           set(MUSL_SRC "${EMSCRIPTEN_ROOT}/system/lib/libc/musl/src")
           set(EM_LIBC_SRC "${EMSCRIPTEN_ROOT}/system/lib/libc")
           set(WASM_COMPAT_SOURCES
               "${EM_LIBC_SRC}/emscripten_time.c"
               "${MUSL_SRC}/unistd/lseek.c"
               "${MUSL_SRC}/unistd/ftruncate.c"
               "${MUSL_SRC}/unistd/truncate.c"
               "${MUSL_SRC}/stat/fstat.c"
               "${MUSL_SRC}/stat/stat.c"
               "${MUSL_SRC}/stdio/fseek.c"
               "${MUSL_SRC}/stdio/ftell.c"
               "${MUSL_SRC}/time/localtime.c"
               "${MUSL_SRC}/time/mktime.c"
               "${MUSL_SRC}/time/utime.c"
               "${MUSL_SRC}/linux/utimes.c"
               "${MUSL_SRC}/stdlib/strtol.c"
           )
           file(WRITE "${CMAKE_BINARY_DIR}/wasm_compat_inc/features.h"
               "#include \"${MUSL_SRC}/include/features.h\"\n"
               "#undef weak\n"
               "#define weak\n"
           )
           set_source_files_properties(${WASM_COMPAT_SOURCES} PROPERTIES
               INCLUDE_DIRECTORIES "${CMAKE_BINARY_DIR}/wasm_compat_inc;${MUSL_SRC}/include;${MUSL_SRC}/internal;${EMSCRIPTEN_ROOT}/system/lib/libc/musl/arch/emscripten;${EMSCRIPTEN_ROOT}/system/lib/libc/musl/arch/wasm32;${EMSCRIPTEN_ROOT}/system/lib/libc"
               COMPILE_OPTIONS "-fvisibility=hidden"
           )
       endif()
   endif()


    # Newer emscripten SDK uses problematic C23 [[nodiscard]] in promise.h which the eC compiler does not support
    get_filename_component(EMCC_DIR "${CMAKE_C_COMPILER}" DIRECTORY)
    set(ORIG_EMSCRIPTEN_DIR "${EMCC_DIR}/cache/sysroot/include")

    if(EXISTS "${ORIG_EMSCRIPTEN_DIR}/emscripten/promise.h")
        file(MAKE_DIRECTORY "${CMAKE_BINARY_DIR}/emscripten")
        file(COPY "${ORIG_EMSCRIPTEN_DIR}/emscripten/" DESTINATION "${CMAKE_BINARY_DIR}/emscripten")
        if(EXISTS "${ORIG_EMSCRIPTEN_DIR}/emscripten.h")
            file(COPY_FILE "${ORIG_EMSCRIPTEN_DIR}/emscripten.h" "${CMAKE_BINARY_DIR}/emscripten.h")
        endif()

        file(READ "${ORIG_EMSCRIPTEN_DIR}/emscripten/promise.h" PROMISE_H)
        string(REGEX REPLACE "\\[\\[nodiscard\\]\\]" "" PROMISE_H "${PROMISE_H}")
        file(WRITE "${CMAKE_BINARY_DIR}/emscripten/promise.h" "${PROMISE_H}")
    endif()
endif()

if(EXTENSION_NAME STREQUAL "dggal")
   if(DUCKDB_WASM_EXTENSION)
       add_custom_target(build_dggal_deps
           COMMAND ${MAKE_EXE} -C "${EC_DIR}" -f Makefile.wasm.slim -j${N_JOBS} "EXTRA_CFLAGS=-I${CMAKE_BINARY_DIR}"
           COMMAND ${MAKE_EXE} -C "${DGGAL_DIR}" -f Makefile.wasm.slim -j${N_JOBS} "EXTRA_CFLAGS=-I${CMAKE_BINARY_DIR}"
           BYPRODUCTS
               "${DGGAL_DIR}/obj/${PLATFORM}/lib/libdggalSlim.a"
               "${EC_DIR}/obj/${PLATFORM}/lib/libecrtSlim.a"
           COMMENT "Building WebAssembly eC and DGGAL (slim) static libraries with ${N_JOBS} jobs..."
           VERBATIM
       )
   else()
       add_custom_target(build_dggal_deps
           COMMAND ${MAKE_EXE} -C "${EC_DIR}" -j${N_JOBS} ${EC_MAKE_FLAGS}
           COMMAND ${MAKE_EXE} -C "${EC_DIR}/ecrt" -f Makefile.slim -j${N_JOBS} ${EC_MAKE_FLAGS}
           COMMAND ${MAKE_EXE} -C "${DGGAL_DIR}" -f Makefile.dggal.slim -j${N_JOBS} ${EC_MAKE_FLAGS}
           BYPRODUCTS
              "${DGGAL_DIR}/obj/${PLATFORM}/lib/libdggalSlim.a"
              "${EC_DIR}/obj/${PLATFORM}/lib/libecrtSlim.a"
           COMMENT "Building zlib, eC, and DGGAL static (slim) libraries with ${N_JOBS} jobs..."
       )
   endif()

   set(EXTENSION_SOURCES
           src/dggal_ext.c
           src/dggal_common.c
           src/dggal_scalar.c
           src/dggal_hierarchy.c
           src/dggal_lists.c
           src/dggal_geom.c
           src/dggal_patch.c
           ${DGGAL_DIR}/bindings/c/dggal.c
           ${EC_DIR}/bindings/c/ecrt.c
           ${WASM_COMPAT_SOURCES}
   )

   # When compiled in-tree as part of a DuckDB build (via duckdb_extension_load(... SOURCE_DIR ...)),
   # DuckDB provides the C-API build helpers. Build through them so the static target is compiled with
   # DUCKDB_BUILD_STATIC_EXTENSION and tagged DUCKDB_EXTENSION_KIND=CAPI, letting DuckDB's generated
   # loader statically link and auto-register the extension - no separate wrapper CMakeLists needed.
   # Stable vs unstable is driven by the same variables the standalone build uses:
   # DUCKDB_EXTENSION_API_VERSION_UNSTABLE selects the unstable API, otherwise the stable API is targeted
   # at TARGET_DUCKDB_VERSION_*. In-tree neither is set by default, so it falls back to the unstable
   # helpers, which target the exact DuckDB being built.
   if(COMMAND build_static_extension_capi_unstable)
       if(DEFINED DUCKDB_EXTENSION_API_VERSION_UNSTABLE OR NOT DEFINED TARGET_DUCKDB_VERSION_MAJOR)
           build_loadable_extension_capi_unstable(${EXTENSION_NAME} ${EXTENSION_SOURCES})
           build_static_extension_capi_unstable(${EXTENSION_NAME} ${EXTENSION_SOURCES})
       else()
           # TARGET_DUCKDB_VERSION_MINOR/PATCH may be unset - either from a partial standalone
           # TARGET_DUCKDB_VERSION (e.g. "v1" or "v1.2"), or from a duckdb_extension_load() caller that
           # only defines a partial version. The stable helpers take MAJOR MINOR PATCH positionally, so
           # default the missing parts to 0 (semver: "v1" -> 1.0.0).
           if(NOT DEFINED TARGET_DUCKDB_VERSION_MINOR)
               set(TARGET_DUCKDB_VERSION_MINOR 0)
           endif()
           if(NOT DEFINED TARGET_DUCKDB_VERSION_PATCH)
               set(TARGET_DUCKDB_VERSION_PATCH 0)
           endif()
           build_loadable_extension_capi(${EXTENSION_NAME} ${TARGET_DUCKDB_VERSION_MAJOR} ${TARGET_DUCKDB_VERSION_MINOR} ${TARGET_DUCKDB_VERSION_PATCH} ${EXTENSION_SOURCES})
           build_static_extension_capi(${EXTENSION_NAME} ${TARGET_DUCKDB_VERSION_MAJOR} ${TARGET_DUCKDB_VERSION_MINOR} ${TARGET_DUCKDB_VERSION_PATCH} ${EXTENSION_SOURCES})
       endif()
       foreach(_capi_target ${EXTENSION_NAME}_loadable_extension ${EXTENSION_NAME}_extension)
           target_include_directories(${_capi_target} PRIVATE src/include)
       endforeach()
       return()
   endif()

   if(MSVC)
       set(MINGW_OBJS "")
       set(MINGW_EXT_FLAGS
           -O2 -std=gnu11 -fno-strict-aliasing -DEC_STATIC
           -DDUCKDB_EXTENSION_API_VERSION_MAJOR=${TARGET_DUCKDB_VERSION_MAJOR}
           -DDUCKDB_EXTENSION_API_VERSION_MINOR=${TARGET_DUCKDB_VERSION_MINOR}
           -DDUCKDB_EXTENSION_API_VERSION_PATCH=${TARGET_DUCKDB_VERSION_PATCH}
           -DDUCKDB_EXTENSION_NAME=${EXTENSION_NAME}
           -DDUCKDB_BUILD_LOADABLE_EXTENSION
           "-I${CMAKE_CURRENT_SOURCE_DIR}/src/include"
           "-I${CMAKE_CURRENT_SOURCE_DIR}/duckdb_capi"
           "-I${DGGAL_DIR}/bindings/c"
           "-I${EC_DIR}/bindings/c"
       )
       foreach(SRC ${EXTENSION_SOURCES})
           get_filename_component(NAME "${SRC}" NAME_WE)
           set(OBJ "${CMAKE_BINARY_DIR}/${NAME}.obj")
           add_custom_command(
               OUTPUT "${OBJ}"
               COMMAND x86_64-w64-mingw32-gcc ${MINGW_EXT_FLAGS} -c "${SRC}" -o "${OBJ}"
               DEPENDS "${SRC}" build_dggal_deps
               WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
           )
           list(APPEND MINGW_OBJS "${OBJ}")
       endforeach()
       add_library(${EXTENSION_NAME} SHARED ${MINGW_OBJS})
       set_target_properties(${EXTENSION_NAME} PROPERTIES LINKER_LANGUAGE C)
   elseif (DUCKDB_WASM_EXTENSION)
      add_library(${EXTENSION_NAME} STATIC ${EXTENSION_SOURCES})
   else()
   	add_library(${EXTENSION_NAME} SHARED ${EXTENSION_SOURCES})
   endif()

   add_dependencies(${EXTENSION_NAME} build_dggal_deps)

   # Hide symbols
   set(CMAKE_CXX_VISIBILITY_PRESET hidden)
   set(CMAKE_C_VISIBILITY_PRESET hidden)
   set(VISIBILITY_INLINES_HIDDEN ON)
   set(CMAKE_C_FLAGS_RELEASE "${CMAKE_C_FLAGS_RELEASE} -s")
   set(CMAKE_CXX_FLAGS_RELEASE "${CMAKE_CXX_FLAGS_RELEASE} -s")

   if(WIN32)
      if("$ENV{DUCKDB_PLATFORM}" STREQUAL "windows_amd64_mingw" OR "${DUCKDB_PLATFORM}" STREQUAL "windows_amd64_mingw")
         set_target_properties(dggal PROPERTIES PREFIX "lib")
      else()
         set_target_properties(dggal PROPERTIES PREFIX "")
      endif()
   endif()

   target_compile_options(${EXTENSION_NAME} PRIVATE -std=gnu11 -fno-strict-aliasing -fpic -DEC_STATIC)

   if(NOT MSVC AND NOT APPLE AND NOT EMSCRIPTEN)
      target_compile_options(dggal PRIVATE
         -Os
         -fvisibility=hidden
         -ffunction-sections
         -fdata-sections
         -fno-unwind-tables
         -fno-asynchronous-unwind-tables
      )
      target_link_options(dggal PRIVATE
         -Wl,--gc-sections
         -Wl,--exclude-libs,ALL
         -Wl,-Bsymbolic
         -Wl,--strip-all
      )
   endif()

   # Include own headers
   target_include_directories(${EXTENSION_NAME} PRIVATE src/include)

   # Include DuckDB C API headers
   target_include_directories(${EXTENSION_NAME} PRIVATE duckdb_capi)

   target_include_directories(${EXTENSION_NAME} PRIVATE
           ${DGGAL_DIR}/bindings/c
           ${EC_DIR}/bindings/c
   )

   if(DUCKDB_WASM_EXTENSION)
       target_link_libraries(${EXTENSION_NAME} PRIVATE
           "${DGGAL_DIR}/obj/${PLATFORM}/lib/libdggalSlim.a"
           "${EC_DIR}/obj/${PLATFORM}/lib/libecrtSlim.a"
       )
   else()
      target_link_libraries(${EXTENSION_NAME} PRIVATE
              ${DGGAL_DIR}/obj/${PLATFORM}/lib/libdggalSlim.a
              ${EC_DIR}/obj/${PLATFORM}/lib/libecrtSlim.a
      )
   endif()

   if(UNIX)
       target_link_libraries(${EXTENSION_NAME} PRIVATE m dl pthread)
   endif()

   if(MSVC)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-libgcc-file-name OUTPUT_VARIABLE MINGW_LIBGCC OUTPUT_STRIP_TRAILING_WHITESPACE)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-file-name=libmingwex.a OUTPUT_VARIABLE MINGW_LIBMINGWEX OUTPUT_STRIP_TRAILING_WHITESPACE)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-file-name=libm.a OUTPUT_VARIABLE MINGW_LIBM OUTPUT_STRIP_TRAILING_WHITESPACE)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-file-name=libucrt.a OUTPUT_VARIABLE MINGW_LIBUCRT OUTPUT_STRIP_TRAILING_WHITESPACE)
       target_link_libraries(${EXTENSION_NAME} PRIVATE
           msvcrt.lib ucrt.lib vcruntime.lib legacy_stdio_definitions.lib oldnames.lib
           "${MINGW_LIBMINGWEX}"
           "${MINGW_LIBM}"
           "${MINGW_LIBUCRT}"
           "${MINGW_LIBGCC}"
       )
       target_link_options(${EXTENSION_NAME} PRIVATE "/EXPORT:${EXTENSION_NAME}_init_c_api")
   endif()

   if(UNIX)
       target_link_libraries(${EXTENSION_NAME} PRIVATE m dl pthread)
   endif()

   if(MSVC)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-libgcc-file-name OUTPUT_VARIABLE MINGW_LIBGCC OUTPUT_STRIP_TRAILING_WHITESPACE)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-file-name=libmingwex.a OUTPUT_VARIABLE MINGW_LIBMINGWEX OUTPUT_STRIP_TRAILING_WHITESPACE)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-file-name=libm.a OUTPUT_VARIABLE MINGW_LIBM OUTPUT_STRIP_TRAILING_WHITESPACE)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-file-name=libucrt.a OUTPUT_VARIABLE MINGW_LIBUCRT OUTPUT_STRIP_TRAILING_WHITESPACE)
       target_link_libraries(${EXTENSION_NAME} PRIVATE
           msvcrt.lib ucrt.lib vcruntime.lib legacy_stdio_definitions.lib oldnames.lib
           "${MINGW_LIBMINGWEX}"
           "${MINGW_LIBM}"
           "${MINGW_LIBUCRT}"
           "${MINGW_LIBGCC}"
       )
       target_link_options(${EXTENSION_NAME} PRIVATE "/EXPORT:${EXTENSION_NAME}_init_c_api")
   endif()

   if(WIN32)
      target_link_libraries(dggal PRIVATE
          winmm
          mpr
      )
   endif()

   if(DUCKDB_WASM_EXTENSION)
       file(WRITE "${CMAKE_BINARY_DIR}/merge_dggal.mri"
           "CREATE ${CMAKE_BINARY_DIR}/libdggal.a\n"
           "ADDLIB ${CMAKE_BINARY_DIR}/libdggal_base.a\n"
           "ADDLIB ${DGGAL_DIR}/obj/${PLATFORM}/lib/libdggalSlim.a\n"
           "ADDLIB ${EC_DIR}/obj/${PLATFORM}/lib/libecrtSlim.a\n"
           "${EXTRA_WASM_LIBS}"
           "SAVE\n"
           "END\n"
       )
       add_custom_command(TARGET dggal PRE_LINK
           COMMAND ${CMAKE_COMMAND} -E remove -f "${CMAKE_BINARY_DIR}/libdggal.a" "${CMAKE_BINARY_DIR}/libdggal_base.a"
       )
       add_custom_command(TARGET dggal POST_BUILD
           COMMAND ${CMAKE_COMMAND} -E rename "${CMAKE_BINARY_DIR}/libdggal.a" "${CMAKE_BINARY_DIR}/libdggal_base.a"
           COMMAND ${CMAKE_AR} -M < "${CMAKE_BINARY_DIR}/merge_dggal.mri"
           COMMENT "Merging static libraries into libdggal.a for WASM"
       )
   endif()

else()
    # dggal_store extension target

   if(DUCKDB_WASM_EXTENSION)
       add_custom_target(build_dggal_deps
           COMMAND ${MAKE_EXE} -C "${EC_DIR}" -f Makefile.wasm -j${N_JOBS} "EXTRA_CFLAGS=-I${CMAKE_BINARY_DIR}"
           COMMAND ${MAKE_EXE} -C "${DGGAL_DIR}" -f Makefile.wasm -j${N_JOBS} "EXTRA_CFLAGS=-I${CMAKE_BINARY_DIR}"
           BYPRODUCTS
               "${DGGAL_DIR}/obj/${PLATFORM}/lib/libdggalStatic.a"
               "${EC_DIR}/obj/${PLATFORM}/lib/libecrtStatic.a"
               "${EC_DIR}/deps/zlib/obj/release.${PLATFORM}/libz.a"
           COMMENT "Building WebAssembly eC and DGGAL static libraries with ${N_JOBS} jobs..."
           VERBATIM
       )
        add_custom_target(build_dggal_store_deps
            DEPENDS build_dggal_deps
            COMMAND ${MAKE_EXE} -C "${ECSQLITE_DIR}" -j${N_JOBS} ARCH=x32 SQLITE_NOREGEXP=1
            COMMAND ${MAKE_EXE} -C "${ECSQLITE_DIR}" -f Makefile.static -j${N_JOBS} COMPILER=wasm SQLITE_NOREGEXP=1
            COMMAND ${MAKE_EXE} -C "${DGGAL_DIR}/dggsStore" -f Makefile.static -j${N_JOBS} COMPILER=wasm
            BYPRODUCTS
                "${DGGAL_DIR}/dggsStore/obj/static.${PLATFORM}/libdggsStore.a"
                "${ECSQLITE_DIR}/obj/${PLATFORM}/lib/libeCSQLiteStatic.a"
            COMMENT "Building WebAssembly eCSQLite and dggsStore static libraries..."
        )
   else()
       add_custom_target(build_dggal_deps
           COMMAND ${MAKE_EXE} -C "${EC_DIR}/deps/zlib" -j${N_JOBS} ${EC_MAKE_FLAGS}
           COMMAND ${MAKE_EXE} -C "${EC_DIR}" -j${N_JOBS} ${EC_MAKE_FLAGS}
           COMMAND ${MAKE_EXE} -C "${DGGAL_DIR}" -j${N_JOBS} ${EC_MAKE_FLAGS}
           BYPRODUCTS
              "${DGGAL_DIR}/obj/${PLATFORM}/lib/libdggalStatic.a"
              "${EC_DIR}/obj/${PLATFORM}/lib/libecrtStatic.a"
              "${EC_DIR}/deps/zlib/obj/release.${PLATFORM}/libz.a"
           COMMENT "Building zlib, eC, and DGGAL static libraries with ${N_JOBS} jobs..."
       )
        add_custom_target(build_dggal_store_deps
            DEPENDS build_dggal_deps
            COMMAND ${MAKE_EXE} -C "${ECSQLITE_DIR}" -j${N_JOBS} SQLITE_NOREGEXP=1 ${EC_MAKE_FLAGS}
            COMMAND ${MAKE_EXE} -C "${ECSQLITE_DIR}" -f Makefile.static -j${N_JOBS} SQLITE_NOREGEXP=1 ${EC_MAKE_FLAGS}
            COMMAND ${MAKE_EXE} -C "${DGGAL_DIR}/dggsStore" -f Makefile.static -j${N_JOBS} ${EC_MAKE_FLAGS}
            BYPRODUCTS
                "${DGGAL_DIR}/dggsStore/obj/static.${PLATFORM}/libdggsStore.a"
                "${ECSQLITE_DIR}/obj/${PLATFORM}/lib/libeCSQLiteStatic.a"
            COMMENT "Building eCSQLite and dggsStore static libraries..."
        )
   endif()

    set(STORE_EXTENSION_SOURCES
       src/dggal_store_ext.c
       src/dggal_common.c
       src/dggal_scalar.c
       src/dggal_hierarchy.c
       src/dggal_lists.c
       src/dggal_geom.c
       src/dggal_patch.c
       src/dggal_store.c
       ${DGGAL_DIR}/dggsStore/bindings/c/dggsStore.c
       ${DGGAL_DIR}/bindings/c/dggal.c
       ${EC_DIR}/bindings/c/ecrt.c
       ${WASM_COMPAT_SOURCES}
    )

    if(MSVC)
       set(STORE_MINGW_OBJS "")
       set(STORE_MINGW_EXT_FLAGS
           -O2 -std=gnu11 -fno-strict-aliasing -DEC_STATIC
           -DDUCKDB_EXTENSION_API_VERSION_MAJOR=${TARGET_DUCKDB_VERSION_MAJOR}
           -DDUCKDB_EXTENSION_API_VERSION_MINOR=${TARGET_DUCKDB_VERSION_MINOR}
           -DDUCKDB_EXTENSION_API_VERSION_PATCH=${TARGET_DUCKDB_VERSION_PATCH}
           -DDUCKDB_EXTENSION_NAME=dggal_store
           -DDUCKDB_BUILD_LOADABLE_EXTENSION
           "-I${CMAKE_CURRENT_SOURCE_DIR}/src/include"
           "-I${CMAKE_CURRENT_SOURCE_DIR}/duckdb_capi"
           "-I${DGGAL_DIR}/dggsStore/bindings/c"
           "-I${DGGAL_DIR}/bindings/c"
           "-I${EC_DIR}/bindings/c"
       )
       foreach(SRC ${STORE_EXTENSION_SOURCES})
           get_filename_component(NAME "${SRC}" NAME_WE)
           set(OBJ "${CMAKE_BINARY_DIR}/${NAME}_store.obj")
           add_custom_command(
               OUTPUT "${OBJ}"
               COMMAND x86_64-w64-mingw32-gcc ${STORE_MINGW_EXT_FLAGS} -c "${SRC}" -o "${OBJ}"
               DEPENDS "${SRC}" build_dggal_store_deps
               WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
           )
           list(APPEND STORE_MINGW_OBJS "${OBJ}")
       endforeach()
       add_library(dggal_store SHARED ${STORE_MINGW_OBJS})
       set_target_properties(dggal_store PROPERTIES LINKER_LANGUAGE C)
    elseif (DUCKDB_WASM_EXTENSION)
       add_library(dggal_store STATIC ${STORE_EXTENSION_SOURCES})
    else()
       add_library(dggal_store SHARED ${STORE_EXTENSION_SOURCES})
    endif()

    add_dependencies(dggal_store build_dggal_store_deps)

    set(CMAKE_C_VISIBILITY_PRESET hidden)
    set(VISIBILITY_INLINES_HIDDEN ON)
    set(CMAKE_C_FLAGS_RELEASE "${CMAKE_C_FLAGS_RELEASE} -s")

    if(WIN32)
      if("$ENV{DUCKDB_PLATFORM}" STREQUAL "windows_amd64_mingw" OR "${DUCKDB_PLATFORM}" STREQUAL "windows_amd64_mingw")
         set_target_properties(dggal_store PROPERTIES PREFIX "lib")
      else()
         set_target_properties(dggal_store PROPERTIES PREFIX "")
      endif()
    endif()

    target_compile_options(dggal_store PRIVATE -std=gnu11 -fno-strict-aliasing -fpic -DEC_STATIC)

    target_include_directories(dggal_store PRIVATE
        duckdb_capi
        ${DGGAL_DIR}/dggsStore/bindings/c
        ${DGGAL_DIR}/bindings/c
        ${EC_DIR}/bindings/c
    )

    target_link_libraries(dggal_store PRIVATE
        ${DGGAL_DIR}/dggsStore/obj/static.${PLATFORM}/libdggsStore.a
        ${DGGAL_DIR}/obj/${PLATFORM}/lib/libdggalStatic.a
        ${ECSQLITE_DIR}/obj/${PLATFORM}/lib/libeCSQLiteStatic.a
        ${EC_DIR}/obj/${PLATFORM}/lib/libecrtStatic.a
        ${EC_DIR}/deps/zlib/obj/release.${PLATFORM}/libz.a
    )

    if(UNIX)
       target_link_libraries(${EXTENSION_NAME} PRIVATE m dl pthread)
    endif()

    if(MSVC)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-libgcc-file-name OUTPUT_VARIABLE MINGW_LIBGCC OUTPUT_STRIP_TRAILING_WHITESPACE)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-file-name=libmingwex.a OUTPUT_VARIABLE MINGW_LIBMINGWEX OUTPUT_STRIP_TRAILING_WHITESPACE)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-file-name=libm.a OUTPUT_VARIABLE MINGW_LIBM OUTPUT_STRIP_TRAILING_WHITESPACE)
       execute_process(COMMAND x86_64-w64-mingw32-gcc -print-file-name=libucrt.a OUTPUT_VARIABLE MINGW_LIBUCRT OUTPUT_STRIP_TRAILING_WHITESPACE)
       target_link_libraries(${EXTENSION_NAME} PRIVATE
           msvcrt.lib ucrt.lib vcruntime.lib legacy_stdio_definitions.lib oldnames.lib
           "${MINGW_LIBMINGWEX}"
           "${MINGW_LIBM}"
           "${MINGW_LIBUCRT}"
           "${MINGW_LIBGCC}"
       )
       target_link_options(${EXTENSION_NAME} PRIVATE "/EXPORT:${EXTENSION_NAME}_init_c_api")
    endif()

    if(WIN32)
       target_link_libraries(dggal_store PRIVATE
           winmm
           mpr
       )
    endif()

    if(UNIX AND NOT APPLE)
        target_link_options(dggal_store PRIVATE "-Wl,--exclude-libs,ALL")
    endif()

    if(DUCKDB_WASM_EXTENSION)
       file(WRITE "${CMAKE_BINARY_DIR}/merge_dggal_store.mri"
           "CREATE ${CMAKE_BINARY_DIR}/libdggal_store.a\n"
           "ADDLIB ${CMAKE_BINARY_DIR}/libdggal_store_base.a\n"
           "ADDLIB ${DGGAL_DIR}/dggsStore/obj/static.${PLATFORM}/libdggsStore.a\n"
           "ADDLIB ${DGGAL_DIR}/obj/${PLATFORM}/lib/libdggalStatic.a\n"
           "ADDLIB ${ECSQLITE_DIR}/obj/${PLATFORM}/lib/libeCSQLiteStatic.a\n"
           "ADDLIB ${EC_DIR}/obj/${PLATFORM}/lib/libecrtStatic.a\n"
           "ADDLIB ${EC_DIR}/deps/zlib/obj/release.${PLATFORM}/libz.a\n"
           "${EXTRA_WASM_LIBS}"
           "SAVE\n"
           "END\n"
       )
       add_custom_command(TARGET dggal_store PRE_LINK
           COMMAND ${CMAKE_COMMAND} -E remove -f "${CMAKE_BINARY_DIR}/libdggal_store.a" "${CMAKE_BINARY_DIR}/libdggal_store_base.a"
       )
       add_custom_command(TARGET dggal_store POST_BUILD
           COMMAND ${CMAKE_COMMAND} -E rename "${CMAKE_BINARY_DIR}/libdggal_store.a" "${CMAKE_BINARY_DIR}/libdggal_store_base.a"
           COMMAND ${CMAKE_AR} -M < "${CMAKE_BINARY_DIR}/merge_dggal_store.mri"
           COMMENT "Merging static libraries into libdggal_store.a for WASM"
       )
    endif()

endif()
