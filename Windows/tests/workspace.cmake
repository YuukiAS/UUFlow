execute_process(COMMAND "${SENDER}" --workspace-frames COMMAND "${HOST}" --workspace
    RESULTS_VARIABLE exits OUTPUT_VARIABLE result TIMEOUT 5)
if(NOT exits STREQUAL "0;0" OR NOT result STREQUAL "slot=1 window=2\nslot=2 window=1\nrestored=1 applied=2\n")
    message(FATAL_ERROR "workspace pipe: ${exits} ${result}")
endif()
message(STATUS "${result}")

function(check_size size area)
    execute_process(COMMAND "${SENDER}" --workspace-frames COMMAND "${HOST}" --workspace "${size}"
        RESULTS_VARIABLE exits OUTPUT_VARIABLE result TIMEOUT 5)
    if(NOT exits STREQUAL "0;0" OR NOT result STREQUAL "area=${area}\nslot=1 window=2\nslot=2 window=1\nrestored=1 applied=2\n")
        message(FATAL_ERROR "workspace ${size}: ${exits} ${result}")
    endif()
    message(STATUS "${size} ${result}")
endfunction()
check_size(2560x1600 960x600+0+20)
check_size(1600x2560 400x640+280+0)
check_size(3440x1440 960x401+0+119)
