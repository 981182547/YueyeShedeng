cmake_minimum_required(VERSION 3.16)

# Independent hardware test: never loads the XiaoZhi application or its NVS.
set(SDKCONFIG_DEFAULTS "${CMAKE_CURRENT_LIST_DIR}/ojoy.defaults")
include($ENV{IDF_PATH}/tools/cmake/project.cmake)
idf_build_set_property(MINIMAL_BUILD ON)
set(PROJECT_VER "0.1.0")
project(ojoy_selftest)
