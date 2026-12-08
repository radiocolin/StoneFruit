# A StoneFruit watchface: its src/c/main.c with the shared C, and its
# src/pkjs/face.js followed by the shared JS, as one PebbleKit JS file.
set(FACE_COMMON ${CMAKE_CURRENT_LIST_DIR})

pebble_app(SOURCES src/c/main.c ${FACE_COMMON}/face.c ${FACE_COMMON}/astro.c)
target_include_directories(app INTERFACE ${FACE_COMMON})
if(FACE_SHIFT)
  target_compile_definitions(app INTERFACE FACE_SHIFT=${FACE_SHIFT})
endif()
# The faces work in floating point. Without a multilib for -mcpu=cortex-m3,
# gcc links the ARM-mode libgcc, whose soft-float calls an app can't make:
# link the Thumb one (ARMv7E-M, without DSP instructions in these routines).
execute_process(
  COMMAND ${CMAKE_C_COMPILER} -mthumb -march=armv7e-m -mfloat-abi=soft -print-libgcc-file-name
  OUTPUT_VARIABLE _face_libgcc OUTPUT_STRIP_TRAILING_WHITESPACE)
target_link_libraries(app INTERFACE ${_face_libgcc})

file(READ ${CMAKE_SOURCE_DIR}/src/pkjs/face.js _face_js)
file(READ ${FACE_COMMON}/face.js _common_js)
file(WRITE ${CMAKE_BINARY_DIR}/pkjs/index.js "${_face_js}\n${_common_js}")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
  ${CMAKE_SOURCE_DIR}/src/pkjs/face.js ${FACE_COMMON}/face.js)
pebble_js(SOURCES ${CMAKE_BINARY_DIR}/pkjs/index.js)
