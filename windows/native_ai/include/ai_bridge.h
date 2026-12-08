#pragma once

#include <stdint.h>

#ifdef _WIN32
#define MEMO_AI_API __declspec(dllexport)
#else
#define MEMO_AI_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

MEMO_AI_API void* memo_ai_allocate(uint64_t size);
MEMO_AI_API void memo_ai_release(void* memory);
MEMO_AI_API int32_t memo_ai_list_devices(
    char* output,
    int32_t output_capacity,
    char* error,
    int32_t error_capacity);
MEMO_AI_API void* memo_ai_create(
    const char* model_path_utf8,
    char* error,
    int32_t error_capacity);
MEMO_AI_API void* memo_ai_create_with_config(
    const char* model_path_utf8,
    const char* device_name_utf8,
    int32_t gpu_layers,
    int32_t* out_offloaded_layers,
    int32_t* out_total_layers,
    char* active_device_output,
    int32_t active_device_capacity,
    char* error,
    int32_t error_capacity);
MEMO_AI_API int32_t memo_ai_generate(
    void* engine,
    const char* prompt_utf8,
    int32_t max_tokens,
    char* output,
    int32_t output_capacity,
    char* error,
    int32_t error_capacity);
MEMO_AI_API void memo_ai_cancel(void);
MEMO_AI_API void memo_ai_destroy(void* engine);

#ifdef __cplusplus
}
#endif
