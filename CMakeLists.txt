cmake_minimum_required(VERSION 3.21)
project(AclaraPDF VERSION 0.1.0 LANGUAGES C CXX)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE Release)
endif()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_C_STANDARD 11)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)
if(WIN32)
    # Without NOMINMAX, windows.h (included by PDFium) breaks std::min and std::max.
    add_compile_definitions(NOMINMAX _CRT_SECURE_NO_WARNINGS)
endif()
if(MSVC)
    add_compile_options(/W4 /utf-8)
else()
    add_compile_options(-Wall -Wextra)
endif()

# Set PDFium_DIR to use another PDFium build. By default the pinned one is downloaded.
if(NOT PDFium_DIR)
    if(APPLE)
        set(platform mac)
    elseif(WIN32)
        set(platform win)
    else()
        set(platform linux)
    endif()
    if(CMAKE_SYSTEM_PROCESSOR MATCHES "^(arm64|ARM64|aarch64)$")
        string(APPEND platform "-arm64")
    else()
        string(APPEND platform "-x64")
    endif()
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    execute_process(
        COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/scripts/fetch_pdfium.py" ${platform}
        COMMAND_ERROR_IS_FATAL ANY
    )
    set(PDFium_DIR "${CMAKE_SOURCE_DIR}/third_party/pdfium/${platform}")
endif()
find_package(PDFium REQUIRED)
find_package(Threads REQUIRED)

add_library(aclarapdf_engine STATIC engine/src/engine.cpp)
target_include_directories(aclarapdf_engine PUBLIC engine/include)
target_link_libraries(aclarapdf_engine PRIVATE pdfium)

# The library that the Flutter app loads.
add_library(aclarapdf_c SHARED engine/src/c_api.cpp)
target_compile_definitions(aclarapdf_c PRIVATE ACLARAPDF_BUILD)
target_include_directories(aclarapdf_c PUBLIC engine/include)
target_link_libraries(aclarapdf_c PRIVATE aclarapdf_engine)

add_executable(aclarapdf cli/main.cpp)
target_link_libraries(aclarapdf PRIVATE aclarapdf_engine)

enable_testing()
add_executable(engine_test tests/engine_test.cpp)
target_link_libraries(engine_test PRIVATE aclarapdf_engine Threads::Threads)
add_test(NAME engine COMMAND engine_test)
add_executable(c_api_test tests/c_api_test.c)
target_link_libraries(c_api_test PRIVATE aclarapdf_c)
add_test(NAME c_api COMMAND c_api_test)

if(WIN32)
    target_link_libraries(aclarapdf PRIVATE psapi)
    # Windows looks for the DLL next to the program.
    foreach(program aclarapdf engine_test c_api_test)
        add_custom_command(TARGET ${program} POST_BUILD
            COMMAND ${CMAKE_COMMAND} -E copy_if_different
                $<TARGET_FILE:pdfium> $<TARGET_FILE_DIR:${program}>)
    endforeach()
endif()
