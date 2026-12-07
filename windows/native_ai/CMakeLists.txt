cmake_minimum_required(VERSION 3.14)
project(memo_ai LANGUAGES CXX)

add_library(memo_ai SHARED
  "src/ai_bridge.cpp"
)

target_compile_features(memo_ai PRIVATE cxx_std_17)
target_include_directories(memo_ai PRIVATE "include")
target_link_libraries(memo_ai PRIVATE llama)
target_compile_definitions(memo_ai PRIVATE MEMO_AI_BUILD)

set_target_properties(memo_ai PROPERTIES
  OUTPUT_NAME "memo_ai"
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/runner"
)

if(MSVC)
  target_compile_options(memo_ai PRIVATE /W4 /wd4996)
endif()
