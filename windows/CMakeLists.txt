# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(memo LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "memo")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Set a concrete install prefix before adding llama.cpp so its generated install
# scripts don't inherit Flutter's target-file generator expression.
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT OR
   CMAKE_INSTALL_PREFIX STREQUAL "$<TARGET_FILE_DIR:memo>")
  set(CMAKE_INSTALL_PREFIX "${CMAKE_BINARY_DIR}/runner" CACHE PATH "..." FORCE)
endif()

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd4100)
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Build llama.cpp from its pinned source as part of this application. No server
# or runtime network connection is used by inference.
include(FetchContent)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_COMMON OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_APP OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_UI OFF CACHE BOOL "" FORCE)
set(LLAMA_OPENSSL OFF CACHE BOOL "" FORCE)
set(LLAMA_SUBPROCESS OFF CACHE BOOL "" FORCE)
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)

option(MEMO_ENABLE_VULKAN "Enable Vulkan GPU acceleration for llama.cpp" ON)
if(MEMO_ENABLE_VULKAN)
  if(NOT DEFINED ENV{VULKAN_SDK})
    file(GLOB _memo_vulkan_sdks LIST_DIRECTORIES true "C:/VulkanSDK/*")
    if(_memo_vulkan_sdks)
      list(SORT _memo_vulkan_sdks COMPARE NATURAL ORDER DESCENDING)
      list(GET _memo_vulkan_sdks 0 _memo_vulkan_sdk)
      set(ENV{VULKAN_SDK} "${_memo_vulkan_sdk}")
    endif()
  endif()
  if(DEFINED ENV{VULKAN_SDK})
    list(APPEND CMAKE_PREFIX_PATH "$ENV{VULKAN_SDK}")
  endif()
  find_package(Vulkan COMPONENTS glslc QUIET)
  find_package(SPIRV-Headers CONFIG QUIET)
  if(Vulkan_FOUND AND Vulkan_GLSLC_EXECUTABLE AND SPIRV-Headers_FOUND)
    message(STATUS "Memo: Enabling Vulkan GPU backend (${Vulkan_GLSLC_EXECUTABLE})")
    set(GGML_VULKAN ON CACHE BOOL "" FORCE)
  else()
    message(WARNING "Memo: Vulkan SDK (glslc / SPIRV-Headers) not found; building CPU-only llama.cpp.")
    set(GGML_VULKAN OFF CACHE BOOL "" FORCE)
  endif()
else()
  set(GGML_VULKAN OFF CACHE BOOL "" FORCE)
endif()

# Keep ExternalProject sub-builds (such as ggml-vulkan's vulkan-shaders-gen)
# in a short path under the build root so MSBuild FileTracker (.tlog) stays
# below Windows MAX_PATH during CMake TryCompile.
include(ExternalProject)
set_property(DIRECTORY PROPERTY EP_BASE "${CMAKE_BINARY_DIR}/ep")

FetchContent_Declare(
  llama_cpp
  GIT_REPOSITORY https://github.com/ggml-org/llama.cpp.git
  GIT_TAG v1.1.1
  GIT_SHALLOW TRUE
)
FetchContent_MakeAvailable(llama_cpp)

# ggml passes optional gradient accumulator pointers to bool parameters; MSVC
# warns about those intentional pointer-to-bool conversions in ggml-base.
if(MSVC AND TARGET ggml-base)
  target_compile_options(ggml-base PRIVATE /wd4047 /wd4024)
endif()

set_property(DIRECTORY PROPERTY EP_BASE "")

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")
add_subdirectory("native_ai")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)

set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}/$<CONFIG>")
set(INSTALL_BUNDLE_DATA_DIR "${INSTALL_BUNDLE_LIB_DIR}/data")
set(MEMO_MODEL_FILENAME "qwen2.5-3b-instruct-q4_k_m.gguf")
set(MEMO_MODEL_SOURCE_FILE
  "${CMAKE_CURRENT_SOURCE_DIR}/../model/${MEMO_MODEL_FILENAME}"
  CACHE FILEPATH "Path to the existing Memo GGUF model"
)

if(NOT EXISTS "${MEMO_MODEL_SOURCE_FILE}")
  message(FATAL_ERROR
    "Memo's local GGUF model was not found at ${MEMO_MODEL_SOURCE_FILE}. "
    "Set MEMO_MODEL_SOURCE_FILE to the existing model file."
  )
endif()

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)
install(TARGETS memo_ai RUNTIME DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)
install(FILES "${MEMO_MODEL_SOURCE_FILE}"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)
install(FILES
  "${llama_cpp_SOURCE_DIR}/LICENSE"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}/licenses"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the hook/build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
