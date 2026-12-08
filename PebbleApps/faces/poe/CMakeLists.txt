cmake_minimum_required(VERSION 3.20)
find_package(PebbleSDK REQUIRED HINTS $ENV{PEBBLE_SDK})
project(poe C)
pebble_app(SOURCES src/c/main.c)
