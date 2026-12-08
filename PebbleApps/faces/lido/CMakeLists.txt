cmake_minimum_required(VERSION 3.20)
find_package(PebbleSDK REQUIRED HINTS $ENV{PEBBLE_SDK})
project(lido C)
include(../common/face.cmake)
