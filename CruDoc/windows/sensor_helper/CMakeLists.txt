# The sensor helper: see main.cpp. A project of its own because it is built
# twice, for 32-bit and 64-bit drivers (../CMakeLists.txt).
cmake_minimum_required(VERSION 3.15)
project(crudoc_sensor LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
# The C++ library goes inside the program: clinic PCs often lack the 32-bit one.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded")

if(CMAKE_SIZEOF_VOID_P EQUAL 4)
  set(BITS 32)
else()
  set(BITS 64)
endif()

add_executable(crudoc_sensor WIN32 main.cpp)
set_target_properties(crudoc_sensor PROPERTIES OUTPUT_NAME "crudoc_sensor${BITS}")
target_compile_definitions(crudoc_sensor PRIVATE UNICODE _UNICODE NOMINMAX)
target_compile_options(crudoc_sensor PRIVATE /W4 /WX /EHsc /utf-8)
target_link_libraries(crudoc_sensor PRIVATE user32)

# A pretend TWAIN manager and sensor, for tests only. Never shipped.
option(FAKE_SENSOR "Build the stand-in TWAIN manager" OFF)
if(FAKE_SENSOR)
  add_library(fake_twain SHARED test/fake_twain.cpp)
  set_target_properties(fake_twain PROPERTIES OUTPUT_NAME "fake_twain${BITS}")
  target_compile_options(fake_twain PRIVATE /W4 /WX /EHsc /utf-8)
  target_compile_definitions(fake_twain PRIVATE _CRT_SECURE_NO_WARNINGS)
  target_link_libraries(fake_twain PRIVATE user32)
endif()
