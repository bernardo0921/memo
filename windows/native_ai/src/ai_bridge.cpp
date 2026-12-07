#include "ai_bridge.h"

#include "llama.h"

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstring>
#include <exception>
#include <filesystem>
#include <memory>
#include <new>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

namespace {

constexpr uint32_t kContextSize = 4096;
constexpr int32_t kBatchSize = 4096;
std::atomic_bool g_cancel_requested{false};

struct AiEngine {
  llama_model* model = nullptr;
  llama_context* context = nullptr;

  ~AiEngine() {
    if (context != nullptr) llama_free(context);
    if (model != nullptr) llama_model_free(model);
  }
};

struct BatchScope {
  explicit BatchScope(llama_batch value) : batch(value) {}
  ~BatchScope() { llama_batch_free(batch); }
  llama_batch batch;
};

struct SamplerScope {
  explicit SamplerScope(llama_sampler* value) : sampler(value) {}
  ~SamplerScope() {
    if (sampler != nullptr) llama_sampler_free(sampler);
  }
  llama_sampler* sampler;
};

void set_error(char* error, int32_t capacity, const std::string& message) {
  if (error == nullptr || capacity <= 0) return;
  const auto count = std::min(
      message.size(),
      static_cast<size_t>(capacity - 1));
  std::memcpy(error, message.data(), count);
  error[count] = '\0';
}

bool should_abort(void*) {
  return g_cancel_requested.load(std::memory_order_relaxed);
}

std::string format_prompt(
    const llama_model* model,
    const std::string& system,
    const std::string& user) {
  const char* chat_template = llama_model_chat_template(model, nullptr);
  if (chat_template == nullptr) {
    return "<|im_start|>system\n" + system +
        "<|im_end|>\n<|im_start|>user\n" + user +
        "<|im_end|>\n<|im_start|>assistant\n";
  }

  const llama_chat_message messages[] = {
      {"system", system.c_str()},
      {"user", user.c_str()},
  };
  std::vector<char> buffer(64 * 1024);
  const int32_t length = llama_chat_apply_template(
      chat_template,
      messages,
      2,
      true,
      buffer.data(),
      static_cast<int32_t>(buffer.size()));
  if (length <= 0 || static_cast<size_t>(length) >= buffer.size()) {
    throw std::runtime_error("The model's chat template could not format the prompt.");
  }
  return std::string(buffer.data(), static_cast<size_t>(length));
}

std::string token_piece(const llama_vocab* vocab, llama_token token) {
  std::vector<char> buffer(256);
  int32_t length = llama_token_to_piece(
      vocab,
      token,
      buffer.data(),
      static_cast<int32_t>(buffer.size()),
      0,
      false);
  if (length < 0) {
    buffer.resize(static_cast<size_t>(-length));
    length = llama_token_to_piece(
        vocab,
        token,
        buffer.data(),
        static_cast<int32_t>(buffer.size()),
        0,
        false);
  }
  if (length <= 0) return {};
  return std::string(buffer.data(), static_cast<size_t>(length));
}

}  // namespace

extern "C" {

void* memo_ai_allocate(uint64_t size) {
  if (size == 0 || size > static_cast<uint64_t>(SIZE_MAX)) return nullptr;
  return new (std::nothrow) uint8_t[static_cast<size_t>(size)];
}

void memo_ai_release(void* memory) {
  delete[] static_cast<uint8_t*>(memory);
}

void* memo_ai_create(
    const char* model_path_utf8,
    char* error,
    int32_t error_capacity) {
  try {
    if (model_path_utf8 == nullptr || model_path_utf8[0] == '\0') {
      throw std::runtime_error("The model path is empty.");
    }
    const auto model_path = std::filesystem::u8path(model_path_utf8);
    if (!std::filesystem::exists(model_path)) {
      throw std::runtime_error("The local GGUF model file does not exist.");
    }

    llama_backend_init();
    auto engine = std::make_unique<AiEngine>();
    auto model_params = llama_model_default_params();
    model_params.n_gpu_layers = 0;
    engine->model = llama_model_load_from_file(
        model_path_utf8,
        model_params);
    if (engine->model == nullptr) {
      throw std::runtime_error("llama.cpp could not load the GGUF model.");
    }

    auto context_params = llama_context_default_params();
    context_params.n_ctx = kContextSize;
    context_params.n_batch = kBatchSize;
    context_params.n_ubatch = 512;
    const auto hardware_threads = std::max(1u, std::thread::hardware_concurrency());
    const auto inference_threads = static_cast<int32_t>(
        std::min(hardware_threads, 6u));
    context_params.n_threads = inference_threads;
    context_params.n_threads_batch = inference_threads;
    context_params.abort_callback = should_abort;
    engine->context = llama_init_from_model(engine->model, context_params);
    if (engine->context == nullptr) {
      throw std::runtime_error("llama.cpp could not create an inference context.");
    }
    return engine.release();
  } catch (const std::exception& exception) {
    llama_backend_free();
    set_error(error, error_capacity, exception.what());
    return nullptr;
  } catch (...) {
    llama_backend_free();
    set_error(error, error_capacity, "Unknown error while loading the local model.");
    return nullptr;
  }
}

int32_t memo_ai_generate(
    void* opaque_engine,
    const char* prompt_utf8,
    int32_t max_tokens,
    char* output,
    int32_t output_capacity,
    char* error,
    int32_t error_capacity) {
  try {
    if (opaque_engine == nullptr || prompt_utf8 == nullptr ||
        output == nullptr || output_capacity <= 1) {
      throw std::runtime_error("The local AI request has invalid arguments.");
    }
    auto* engine = static_cast<AiEngine*>(opaque_engine);
    auto* context = engine->context;
    const auto* vocab = llama_model_get_vocab(engine->model);
    const std::string user_prompt(prompt_utf8);
    const std::string formatted = format_prompt(
        engine->model,
        "You are a private diary assistant. Answer from the supplied local "
        "records only. Never invent facts or dates. Clearly say when records "
        "do not contain enough information. Cite factual claims with the "
        "provided source IDs.",
        user_prompt);

    std::vector<llama_token> tokens(kContextSize);
    int32_t token_count = llama_tokenize(
        vocab,
        formatted.c_str(),
        static_cast<int32_t>(formatted.size()),
        tokens.data(),
        static_cast<int32_t>(tokens.size()),
        false,
        true);
    if (token_count < 0) {
      tokens.resize(static_cast<size_t>(-token_count));
      token_count = llama_tokenize(
          vocab,
          formatted.c_str(),
          static_cast<int32_t>(formatted.size()),
          tokens.data(),
          static_cast<int32_t>(tokens.size()),
          false,
          true);
    }
    if (token_count <= 0 ||
        token_count + max_tokens >= static_cast<int32_t>(kContextSize)) {
      throw std::runtime_error(
          "The retrieved diary context is too long. Try a more specific question.");
    }
    tokens.resize(static_cast<size_t>(token_count));
    llama_memory_clear(llama_get_memory(context), true);

    BatchScope batch_scope(llama_batch_init(token_count, 0, 1));
    auto& batch = batch_scope.batch;
    if (batch.token == nullptr || batch.pos == nullptr ||
        batch.n_seq_id == nullptr || batch.seq_id == nullptr ||
        batch.logits == nullptr) {
      throw std::runtime_error("Could not allocate an inference batch.");
    }
    for (int32_t index = 0; index < token_count; ++index) {
      batch.token[index] = tokens[static_cast<size_t>(index)];
      batch.pos[index] = index;
      batch.n_seq_id[index] = 1;
      batch.seq_id[index][0] = 0;
      batch.logits[index] = index == token_count - 1;
    }
    batch.n_tokens = token_count;
    g_cancel_requested.store(false, std::memory_order_relaxed);
    const int32_t prompt_result = llama_decode(context, batch);
    if (prompt_result != 0) {
      if (g_cancel_requested.load(std::memory_order_relaxed)) return 2;
      throw std::runtime_error("llama.cpp could not evaluate the diary prompt.");
    }

    SamplerScope sampler_scope(
        llama_sampler_chain_init(llama_sampler_chain_default_params()));
    auto* sampler = sampler_scope.sampler;
    if (sampler == nullptr) {
      throw std::runtime_error("Could not initialize the local sampler.");
    }
    llama_sampler_chain_add(sampler, llama_sampler_init_greedy());

    std::string generated;
    int32_t position = token_count;
    const auto max_output = static_cast<size_t>(output_capacity - 1);
    for (int32_t index = 0; index < max_tokens; ++index) {
      if (g_cancel_requested.load(std::memory_order_relaxed)) break;
      const llama_token token = llama_sampler_sample(sampler, context, -1);
      if (llama_vocab_is_eog(vocab, token)) break;

      const auto piece = token_piece(vocab, token);
      if (generated.size() + piece.size() > max_output) {
        generated.append(piece, 0, max_output - generated.size());
        break;
      }
      generated += piece;

      batch.n_tokens = 1;
      batch.token[0] = token;
      batch.pos[0] = position++;
      batch.n_seq_id[0] = 1;
      batch.seq_id[0][0] = 0;
      batch.logits[0] = true;
      const int32_t decode_result = llama_decode(context, batch);
      if (decode_result != 0) {
        if (g_cancel_requested.load(std::memory_order_relaxed)) return 2;
        throw std::runtime_error("llama.cpp stopped while generating a response.");
      }
    }

    if (g_cancel_requested.load(std::memory_order_relaxed)) return 2;
    const auto copied = std::min(generated.size(), max_output);
    std::memcpy(output, generated.data(), copied);
    output[copied] = '\0';
    return 0;
  } catch (const std::exception& exception) {
    set_error(error, error_capacity, exception.what());
    return 1;
  } catch (...) {
    set_error(error, error_capacity, "Unknown local inference error.");
    return 1;
  }
}

void memo_ai_cancel(void) {
  g_cancel_requested.store(true, std::memory_order_relaxed);
}

void memo_ai_destroy(void* opaque_engine) {
  delete static_cast<AiEngine*>(opaque_engine);
  llama_backend_free();
}

}  // extern "C"
