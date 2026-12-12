cmake_minimum_required(VERSION 3.22.1)
project(substore_jni LANGUAGES CXX)

set(LIBNODE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../libnode")

add_library(libnode SHARED IMPORTED)
set_target_properties(libnode PROPERTIES
    IMPORTED_LOCATION "${LIBNODE_DIR}/bin/${ANDROID_ABI}/libnode.so"
)

add_library(substore_jni SHARED substore_jni.cpp)
target_include_directories(substore_jni PRIVATE "${LIBNODE_DIR}/include/node")
target_compile_features(substore_jni PRIVATE cxx_std_17)

find_library(log-lib log)
target_link_libraries(substore_jni libnode ${log-lib})
