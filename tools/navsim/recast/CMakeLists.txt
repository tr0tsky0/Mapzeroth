cmake_minimum_required(VERSION 3.15)
project(navbridge CXX)

# Recast/Detour (zlib licence), cloned beside the other shared tools:
#   git clone https://github.com/recastnavigation/recastnavigation "WoW Addons\tools\recastnavigation"
set(RECAST_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../tools/recastnavigation" CACHE PATH "recastnavigation checkout")
set(RECASTNAVIGATION_DEMO OFF CACHE BOOL "" FORCE)
set(RECASTNAVIGATION_TESTS OFF CACHE BOOL "" FORCE)
set(RECASTNAVIGATION_EXAMPLES OFF CACHE BOOL "" FORCE)
set(BUILD_SHARED_LIBS OFF)
set(RECASTNAVIGATION_DT_POLYREF64 ON CACHE BOOL "" FORCE)
add_subdirectory(${RECAST_DIR} recastnavigation)

add_library(navbridge SHARED navbridge.cpp)
set_target_properties(navbridge PROPERTIES CXX_STANDARD 17)
target_link_libraries(navbridge PRIVATE Recast Detour)
