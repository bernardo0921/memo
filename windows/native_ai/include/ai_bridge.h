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
MEMO_AI_API void* memo_ai_create(
    const char* model_path_utf8,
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
