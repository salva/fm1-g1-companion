# Ship the firmware's read-only GFP1 parsers with G1 Companion. No SDK,
# compiler or firmware checkout is required by the installed updater.
set(G1_ROOT "${CMAKE_CURRENT_LIST_DIR}/../g1")
if(DEFINED ENV{G1_SOURCE})
  set(G1_ROOT "$ENV{G1_SOURCE}")
endif()
enable_language(C)
foreach(map fixed dynamic)
  add_executable(read-${map} "${G1_ROOT}/tools/check_library.c")
  install(TARGETS read-${map} RUNTIME DESTINATION "g1/tools" COMPONENT Runtime)
endforeach()
target_compile_definitions(read-dynamic PRIVATE G1_DYNAMIC=1)
add_executable(check-startup "${G1_ROOT}/tools/check_startup.c")
install(TARGETS check-startup RUNTIME DESTINATION "g1/tools" COMPONENT Runtime)
install(PROGRAMS "${CMAKE_CURRENT_LIST_DIR}/g1-companion" DESTINATION "." COMPONENT Runtime)
install(FILES "${CMAKE_CURRENT_LIST_DIR}/fm1/updates.py" DESTINATION "fm1" COMPONENT Runtime)
install(FILES "${G1_ROOT}/tools/sounds.py" DESTINATION "g1/tools" COMPONENT Runtime)
install(FILES "${G1_ROOT}/base/tools/fm1pkg_make.py" "${G1_ROOT}/base/tools/fm1_install.py"
              "${G1_ROOT}/base/tools/fm1ports.py" DESTINATION "g1/base/tools" COMPONENT Runtime)
install(FILES "${G1_ROOT}/base/bsp/LICENSE" "${G1_ROOT}/base/bsp/NOTICE"
        DESTINATION "g1/base" COMPONENT Runtime)
