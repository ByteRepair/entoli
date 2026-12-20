cmake_minimum_required(VERSION 3.10)
set(PROJECT_NAME "entoli_cephalon")
project(${PROJECT_NAME} LANGUAGES CXX)

cmake_policy(VERSION 3.10...3.24)

set(PLUGIN_NAME "${PROJECT_NAME}_plugin")

# Linux answers its own channel rather than the Pigeon contract, so the
# generated cephalon_api.g.cc is not built.
add_library(${PLUGIN_NAME} SHARED
  "bar_window.cc"
  "entoli_cephalon_plugin.cc"
  "screen_encoder.cc"
)
apply_standard_settings(${PLUGIN_NAME})
set_target_properties(${PLUGIN_NAME} PROPERTIES
  CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL)
target_include_directories(${PLUGIN_NAME} INTERFACE
  "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter)
target_link_libraries(${PLUGIN_NAME} PRIVATE PkgConfig::GTK)
