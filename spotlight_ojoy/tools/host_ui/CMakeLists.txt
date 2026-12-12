cmake_minimum_required(VERSION 3.20)
project(spotlight_host_ui LANGUAGES C CXX)
set(CMAKE_CXX_STANDARD 17)
get_filename_component(PROJECT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
set(LVGL_SOURCE "${PROJECT_ROOT}/design/lvgl" CACHE PATH "Official LVGL v9.4.0 source")
if(NOT EXISTS "${LVGL_SOURCE}/lvgl.h")
  message(FATAL_ERROR "Download official LVGL v9.4.0 to design/lvgl first")
endif()
set(LV_BUILD_CONF_PATH "${CMAKE_CURRENT_SOURCE_DIR}/lv_conf.h" CACHE PATH "" FORCE)
set(CONFIG_LV_BUILD_DEMOS OFF CACHE BOOL "" FORCE)
set(CONFIG_LV_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(CONFIG_LV_USE_THORVG_INTERNAL OFF CACHE BOOL "" FORCE)
add_subdirectory("${LVGL_SOURCE}" "${CMAKE_BINARY_DIR}/lvgl" EXCLUDE_FROM_ALL)
# GNU assembler cannot create object paths containing Chinese on Windows.
# CMake tracks these exact copies and refreshes them when the product source changes.
foreach(source ui.h ui.cc refresh_policy.h input_policy.h touch_events.h sp_cn_20.c sp_cn_26.c sp_digits.c)
  configure_file("${PROJECT_ROOT}/main/ui/${source}" "${CMAKE_CURRENT_BINARY_DIR}/ui/${source}" COPYONLY)
endforeach()
add_executable(spotlight_ui_host host_ui.cc
  "${CMAKE_CURRENT_BINARY_DIR}/ui/ui.cc"
  "${CMAKE_CURRENT_BINARY_DIR}/ui/sp_cn_20.c"
  "${CMAKE_CURRENT_BINARY_DIR}/ui/sp_cn_26.c"
  "${CMAKE_CURRENT_BINARY_DIR}/ui/sp_digits.c")
target_include_directories(spotlight_ui_host PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/ui" "${PROJECT_ROOT}/main"
  "${PROJECT_ROOT}/../xiaozhi-esp32-main/tests/ojoy_selftest/main")
target_link_libraries(spotlight_ui_host PRIVATE lvgl::lvgl)
if(MINGW)
  target_link_options(spotlight_ui_host PRIVATE -static -static-libgcc -static-libstdc++)
  target_compile_options(spotlight_ui_host PRIVATE -Wall -Wextra -Werror -finput-charset=UTF-8 -fexec-charset=UTF-8)
endif()
enable_testing()
add_test(NAME round_ui_interactions COMMAND spotlight_ui_host "../../../tools/host_screenshots")
