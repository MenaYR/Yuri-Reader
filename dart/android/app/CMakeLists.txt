# The Node runtime ships as a prebuilt library (app/libs/nodejs-mobile-arm64.aar);
# this only builds the small JNI entry point that starts it.
cmake_minimum_required(VERSION 3.10)
project(yinode LANGUAGES C)

add_library(yinode SHARED src/main/cpp/yinode.c)

target_link_libraries(yinode log dl)
