cmake_minimum_required(VERSION 3.16)
project(cpu-package-power LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_INCLUDE_CURRENT_DIR ON)

find_package(Qt6 REQUIRED COMPONENTS Core)
find_package(KF6CoreAddons REQUIRED)
find_package(KSysGuard REQUIRED)

add_executable(cpu-package-powerd cpu-package-powerd.c)
target_compile_options(cpu-package-powerd PRIVATE -Wall -Wextra)

add_library(ksystemstats_plugin_cpupower MODULE cpupowerplugin.cpp cpupowerplugin.h metadata.json)
set_target_properties(ksystemstats_plugin_cpupower PROPERTIES PREFIX "")
set_source_files_properties(metadata.json PROPERTIES HEADER_FILE_ONLY TRUE)
target_link_libraries(ksystemstats_plugin_cpupower PRIVATE Qt6::Core KF6::CoreAddons KSysGuard::SystemStats)
target_compile_options(ksystemstats_plugin_cpupower PRIVATE -Wall -Wextra)
