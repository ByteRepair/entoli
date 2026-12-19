cmake_minimum_required(VERSION 3.14)

set(PROJECT_NAME "entoli_cephalon")
project(${PROJECT_NAME} LANGUAGES CXX)

# The name the app's generated_plugins.cmake links.
set(PLUGIN_NAME "${PROJECT_NAME}_plugin")

add_library(${PLUGIN_NAME} SHARED
  "include/entoli_cephalon/entoli_cephalon_plugin_c_api.h"
  "entoli_cephalon_plugin.cpp"
  "bar.cpp"
  "capture.cpp"
  "displays.cpp"
  "ghost.cpp"
  "hotkey.cpp"
  "input.cpp"
  "keys.cpp"
  "timers.cpp"
  "win_util.cpp"
  "cephalon_api.g.cpp"
)

# Not apply_standard_settings: it pins C++17 and turns the standard
# library's exceptions off.
target_compile_features(${PLUGIN_NAME} PRIVATE cxx_std_20)
target_compile_options(${PLUGIN_NAME} PRIVATE /W4 /WX /wd4100 /EHsc)
target_compile_definitions(${PLUGIN_NAME} PRIVATE
  FLUTTER_PLUGIN_IMPL NOMINMAX WIN32_LEAN_AND_MEAN
  "$<$<CONFIG:Debug>:_DEBUG>")
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)

target_include_directories(${PLUGIN_NAME} INTERFACE
  "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE
  flutter flutter_wrapper_plugin
  windowscodecs uiautomationcore shcore dwmapi)

set(entoli_cephalon_bundled_libraries "" PARENT_SCOPE)
