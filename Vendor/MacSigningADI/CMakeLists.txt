cmake_minimum_required(VERSION 3.24)
project(WorkTrackerMacSigningADI LANGUAGES C CXX OBJCXX)

if(NOT APPLE)
    message(FATAL_ERROR "MacSigningADI requires the macOS SDK.")
endif()

include(FetchContent)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(UNICORN_ARCH "x86" CACHE STRING "" FORCE)
set(UNICORN_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(UNICORN_INSTALL OFF CACHE BOOL "" FORCE)
set(UNICORN_LEGACY_STATIC_ARCHIVE OFF CACHE BOOL "" FORCE)
set(MACADI_UNICORN_ARCHIVE
    "https://codeload.github.com/unicorn-engine/unicorn/tar.gz/refs/tags/2.1.4"
    CACHE STRING "URL or local copy of the official Unicorn 2.1.4 source archive")
FetchContent_Declare(
    unicorn
    URL "${MACADI_UNICORN_ARCHIVE}"
    URL_HASH SHA256=ea8863f095a0136388694e5a6063afd9bb7650e30243dd6251af59c5ce5601f4
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE
)
FetchContent_MakeAvailable(unicorn)

find_library(FOUNDATION_FRAMEWORK Foundation REQUIRED)
add_executable(mac-signing-adi
    Sources/main.mm
    Sources/CoreADI/core_adi.cpp
    Sources/CoreADI/macho.cpp
    Sources/CoreADI/vm.cpp
)
set_target_properties(mac-signing-adi PROPERTIES
    CXX_STANDARD 17
    CXX_STANDARD_REQUIRED YES
    OBJCXX_STANDARD 17
    OBJCXX_STANDARD_REQUIRED YES
)
target_include_directories(mac-signing-adi PRIVATE Sources/CoreADI)
target_compile_options(mac-signing-adi PRIVATE "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>")
target_link_libraries(mac-signing-adi PRIVATE unicorn "${FOUNDATION_FRAMEWORK}")
