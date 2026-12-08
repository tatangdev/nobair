# SPDX-License-Identifier: GPL-2.0-or-later
# Builds Kepyur's analog/HDZero receiver (third_party/kepyur, GPL-2.0) for macOS
# plus our C bridge (fpv_sdr). Kepyur's sources are used unmodified; the two
# Linux-only spots are replaced from compat/ (see the comments there).
#
# Build-time tools: cmake, ninja, xxd, pkg-config (libusb-1.0),
# mipsel-linux-gnu binutils (wifi-sdr assembles the adapter's on-chip program).
cmake_minimum_required(VERSION 3.22)
project(fpv_sdr C CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

set(KEPYUR ${CMAKE_CURRENT_SOURCE_DIR}/../../third_party/kepyur)
set(KN ${KEPYUR}/native)
if(NOT EXISTS ${KN}/radio/radio.h)
  message(FATAL_ERROR "Kepyur sources missing: git submodule update --init third_party/kepyur && "
                      "git -C third_party/kepyur submodule update --init third_party/wifi-sdr && "
                      "git -C third_party/kepyur/third_party/wifi-sdr submodule update --init external/devourer")
endif()

# analog decoder (as Kepyur's native/CMakeLists.txt)
include(${KN}/dsp/sources.cmake)
add_library(kepyur_dsp STATIC ${KEPYUR_DSP_SOURCES})
target_include_directories(kepyur_dsp PUBLIC ${KN}/dsp)
target_compile_options(kepyur_dsp PRIVATE -O3 -ffast-math -w)

# HDZero decoder
set(HDZ_DSP_SOURCES tables blocks resample fft frontend datalink hdz select)
list(TRANSFORM HDZ_DSP_SOURCES PREPEND ${KN}/dsp/hdz/)
list(TRANSFORM HDZ_DSP_SOURCES APPEND .cpp)
add_library(hdz_dsp STATIC ${HDZ_DSP_SOURCES})
target_include_directories(hdz_dsp PUBLIC ${KN}/dsp/hdz)
target_compile_options(hdz_dsp PRIVATE -O3 -ffast-math -w)

# adapter: wifi-sdr + devourer + libusb (pkg-config)
add_subdirectory(${KEPYUR}/third_party/wifi-sdr wifi-sdr EXCLUDE_FROM_ALL)

# radio: Kepyur's sources, cores.cpp replaced, gettid shim force-included
add_library(kepyur_radio STATIC ${KN}/radio/radio.cpp ${KN}/radio/watch_analog.cpp ${KN}/radio/watch_hdz.cpp
  ${KN}/radio/rules.cpp ${CMAKE_CURRENT_SOURCE_DIR}/compat/cores_macos.cpp)
target_include_directories(kepyur_radio PUBLIC ${KN}/radio)
target_link_libraries(kepyur_radio PUBLIC kepyur_dsp hdz_dsp wsdrcore)
target_compile_options(kepyur_radio PRIVATE -O2 -w -include ${CMAKE_CURRENT_SOURCE_DIR}/compat/kp_macos_compat.h)

# our bridge
add_library(fpv_sdr STATIC fpv_sdr.cpp)
target_include_directories(fpv_sdr PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
target_link_libraries(fpv_sdr PUBLIC kepyur_radio)
target_compile_options(fpv_sdr PRIVATE -O2 -Wall -Wextra)

# The archives a consumer (rust/build.rs) must link, in dependency order.
file(GENERATE OUTPUT ${CMAKE_BINARY_DIR}/link_libs.txt CONTENT
"$<TARGET_FILE:fpv_sdr>\n$<TARGET_FILE:kepyur_radio>\n$<TARGET_FILE:kepyur_dsp>\n$<TARGET_FILE:hdz_dsp>\n$<TARGET_FILE:wsdrcore>\n$<TARGET_FILE:devourer>\n")

# A tiny smoke tool: open the adapter, print status (no adapter -> clean error).
add_executable(fpv_sdr_probe probe.cpp)
target_link_libraries(fpv_sdr_probe PRIVATE fpv_sdr "-framework CoreVideo" "-framework CoreFoundation")
