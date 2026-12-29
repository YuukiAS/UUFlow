execute_process(COMMAND "${SENDER}" --workspace-frames COMMAND "${HOST}" --workspace
    RESULTS_VARIABLE exits OUTPUT_VARIABLE result TIMEOUT 5)
if(NOT exits STREQUAL "0;0" OR NOT result STREQUAL "slot=1 window=2\nslot=2 window=1\nrestored=1 applied=2\n")
    message(FATAL_ERROR "workspace pipe: ${exits} ${result}")
endif()
message(STATUS "${result}")
