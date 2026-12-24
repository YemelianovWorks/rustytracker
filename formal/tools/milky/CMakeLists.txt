cmake_minimum_required(VERSION 3.16)
project(tracker_formal_reference LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT EXISTS "${MILKYTRACKER_ROOT}/src/milkyplay/XModule.cpp")
  message(FATAL_ERROR "MILKYTRACKER_ROOT must be a pinned source checkout")
endif()
set(MILKY_CORE "${MILKYTRACKER_ROOT}/src/milkyplay")
file(GLOB MILKY_LOADERS CONFIGURE_DEPENDS "${MILKY_CORE}/Loader*.cpp")
# Original module/file services; no devices, SDL, GUI, or copied codec algorithms.
add_library(reference_core STATIC ${MILKY_LOADERS}
  "${MILKY_CORE}/XModule.cpp" "${MILKY_CORE}/ExporterXM.cpp"
  "${MILKY_CORE}/XMFile.cpp" "${MILKY_CORE}/LittleEndian.cpp")
target_include_directories(reference_core PUBLIC "${MILKY_CORE}")
target_compile_definitions(reference_core PUBLIC MILKYTRACKER)
add_executable(milky_observer observer.cpp)
target_link_libraries(milky_observer PRIVATE reference_core)
