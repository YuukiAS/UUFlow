# 两端各自启动，接收端没有链接托盘或发送接口。断管后要回到样例原值。
execute_process(COMMAND "${SENDER}" --host-frame COMMAND "${HOST}" --isolated
    RESULTS_VARIABLE exits OUTPUT_VARIABLE result TIMEOUT 5)
if(NOT exits STREQUAL "0;0" OR NOT result STREQUAL "slot=1 input=B\nrestored=A applied=1\n")
    message(FATAL_ERROR "host pipe: ${exits} ${result}")
endif()
message(STATUS "${result}")
execute_process(COMMAND "${SENDER}" --host-frame COMMAND "${HOST}" --invalid
    RESULT_VARIABLE exit TIMEOUT 5)
if(NOT exit STREQUAL "2")
    message(FATAL_ERROR "unexpected argument accepted: ${exit}")
endif()
