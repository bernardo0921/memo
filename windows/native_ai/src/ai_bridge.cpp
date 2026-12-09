#include "ai_bridge.h"

#include "ggml-backend.h"
#include "llama.h"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <exception>
#include <filesystem>
#include <memory>
#include <new>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

namespace {

constexpr uint32_t kContextSize = 4096;
constexpr int32_t kBatchSize = 512;
constexpr int32_t kGpuLayersAuto = -1;
constexpr int32_t kGpuLayersAll = -2;
constexpr size_t kVramHeadroomBytes = 256ull * 1024ull * 1024ull;
std::atomic_bool g_cancel_requested{false};

struct AiEngine {
  llama_model* model = nullptr;
  llama_context* context = nullptr;
  std::vector<llama_token> cached_tokens;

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

void set_cstr(char* buffer, int32_t capacity, const std::string& message) {
  if (buffer == nullptr || capacity <= 0) return;
  const auto count = std::min(
      message.size(),
      static_cast<size_t>(capacity - 1));
  std::memcpy(buffer, message.data(), count);
  buffer[count] = '\0';
}

void set_error(char* error, int32_t capacity, const std::string& message) {
  set_cstr(error, capacity, message);
}

std::string to_lower_ascii(std::string value) {
  std::transform(value.begin(), value.end(), value.begin(), [](unsigned char ch) {
    return static_cast<char>(std::tolower(ch));
  });
  return value;
}

std::string escape_json(const char* input) {
  if (input == nullptr) return {};
  std::string out;
  for (const unsigned char ch : std::string(input)) {
    switch (ch) {
      case '"':
        out += "\\\"";
        break;
      case '\\':
        out += "\\\\";
        break;
      case '\b':
        out += "\\b";
        break;
      case '\f':
        out += "\\f";
        break;
      case '\n':
        out += "\\n";
        break;
      case '\r':
        out += "\\r";
        break;
      case '\t':
        out += "\\t";
        break;
      default:
        if (ch < 0x20) {
          char buf[7];
          std::snprintf(buf, sizeof(buf), "\\u%04x", ch);
          out += buf;
        } else {
          out += static_cast<char>(ch);
        }
        break;
    }
  }
  return out;
}

const char* device_type_name(enum ggml_backend_dev_type type) {
  switch (type) {
    case GGML_BACKEND_DEVICE_TYPE_GPU:
      return "gpu";
    case GGML_BACKEND_DEVICE_TYPE_IGPU:
      return "igpu";
    case GGML_BACKEND_DEVICE_TYPE_CPU:
      return "cpu";
    case GGML_BACKEND_DEVICE_TYPE_ACCEL:
      return "accel";
    default:
      return "other";
  }
}

ggml_backend_dev_t find_best_gpu_device() {
  ggml_backend_dev_t discrete = nullptr;
  ggml_backend_dev_t integrated = nullptr;
  const size_t count = ggml_backend_dev_count();
  for (size_t i = 0; i < count; ++i) {
    ggml_backend_dev_t dev = ggml_backend_dev_get(i);
    if (dev == nullptr) continue;
    const auto type = ggml_backend_dev_type(dev);
    if (type == GGML_BACKEND_DEVICE_TYPE_GPU && discrete == nullptr) {
      discrete = dev;
    } else if (type == GGML_BACKEND_DEVICE_TYPE_IGPU && integrated == nullptr) {
      integrated = dev;
    }
  }
  return discrete != nullptr ? discrete : integrated;
}

ggml_backend_dev_t resolve_device(const char* device_name_utf8, bool& force_cpu) {
  force_cpu = false;
  if (device_name_utf8 == nullptr || device_name_utf8[0] == '\0') {
    return find_best_gpu_device();
  }
  const std::string requested = to_lower_ascii(device_name_utf8);
  if (requested == "auto") {
    return find_best_gpu_device();
  }
  if (requested == "cpu") {
    force_cpu = true;
    return nullptr;
  }

  ggml_backend_dev_t exact = ggml_backend_dev_by_name(device_name_utf8);
  if (exact != nullptr) {
    if (ggml_backend_dev_type(exact) == GGML_BACKEND_DEVICE_TYPE_CPU) {
      force_cpu = true;
      return nullptr;
    }
    return exact;
  }

  return find_best_gpu_device();
}

llama_context_params build_context_params(bool quantized_kv) {
  auto context_params = llama_context_default_params();
  context_params.n_ctx = kContextSize;
  context_params.n_batch = kBatchSize;
  context_params.n_ubatch = kBatchSize;
  context_params.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_AUTO;
  if (quantized_kv) {
    context_params.type_k = GGML_TYPE_Q8_0;
    context_params.type_v = GGML_TYPE_Q8_0;
  }
  const auto hardware_threads = std::max(1u, std::thread::hardware_concurrency());
  context_params.n_threads = static_cast<int32_t>(
      std::min(hardware_threads, 6u));
  context_params.n_threads_batch = static_cast<int32_t>(
      std::min(hardware_threads, 12u));
  return context_params;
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

int32_t memo_ai_list_devices(
    char* output,
    int32_t output_capacity,
    char* error,
    int32_t error_capacity) {
  try {
    if (output == nullptr || output_capacity <= 1) {
      throw std::runtime_error("Invalid output buffer for device listing.");
    }
    llama_backend_init();

    std::ostringstream json;
    json << '[';
    const size_t count = ggml_backend_dev_count();
    bool first = true;
    for (size_t i = 0; i < count; ++i) {
      ggml_backend_dev_t dev = ggml_backend_dev_get(i);
      if (dev == nullptr) continue;
      ggml_backend_dev_props props{};
      ggml_backend_dev_get_props(dev, &props);
      ggml_backend_reg_t reg = ggml_backend_dev_backend_reg(dev);
      const char* reg_name = reg != nullptr ? ggml_backend_reg_name(reg) : "";

      if (!first) json << ',';
      first = false;
      json << '{'
           << "\"id\":\"" << escape_json(props.name) << "\","
           << "\"name\":\"" << escape_json(props.description != nullptr && props.description[0] != '\0' ? props.description : props.name) << "\","
           << "\"backend\":\"" << escape_json(reg_name) << "\","
           << "\"type\":\"" << device_type_name(props.type) << "\","
           << "\"memoryTotalBytes\":" << static_cast<uint64_t>(props.memory_total) << ','
           << "\"memoryFreeBytes\":" << static_cast<uint64_t>(props.memory_free)
           << '}';
    }
    json << ']';

    const std::string payload = json.str();
    if (payload.size() >= static_cast<size_t>(output_capacity)) {
      throw std::runtime_error("Device list output exceeded buffer capacity.");
    }
    std::memcpy(output, payload.data(), payload.size());
    output[payload.size()] = '\0';
    return 0;
  } catch (const std::exception& exception) {
    set_error(error, error_capacity, exception.what());
    return 1;
  } catch (...) {
    set_error(error, error_capacity, "Unknown error while listing compute devices.");
    return 1;
  }
}

void* memo_ai_create_with_config(
    const char* model_path_utf8,
    const char* device_name_utf8,
    int32_t gpu_layers,
    int32_t* out_offloaded_layers,
    int32_t* out_total_layers,
    char* active_device_output,
    int32_t active_device_capacity,
    char* error,
    int32_t error_capacity) {
  try {
    if (out_offloaded_layers != nullptr) *out_offloaded_layers = 0;
    if (out_total_layers != nullptr) *out_total_layers = 0;
    set_cstr(active_device_output, active_device_capacity, "CPU");

    if (model_path_utf8 == nullptr || model_path_utf8[0] == '\0') {
      throw std::runtime_error("The model path is empty.");
    }
    const auto model_path = std::filesystem::u8path(model_path_utf8);
    if (!std::filesystem::exists(model_path)) {
      throw std::runtime_error("The local GGUF model file does not exist.");
    }
    const uint64_t model_file_bytes = std::filesystem::file_size(model_path);

    llama_backend_init();

    bool force_cpu = (gpu_layers == 0);
    ggml_backend_dev_t selected_dev = nullptr;
    if (!force_cpu) {
      selected_dev = resolve_device(device_name_utf8, force_cpu);
    }

    int32_t total_layers = 0;
    {
      auto meta_params = llama_model_default_params();
      meta_params.no_alloc = true;
      meta_params.load_mode = LLAMA_LOAD_MODE_NONE;
      meta_params.n_gpu_layers = 0;
      llama_model* meta_model = llama_model_load_from_file(model_path_utf8, meta_params);
      if (meta_model == nullptr) {
        throw std::runtime_error("llama.cpp could not read the GGUF model metadata.");
      }
      total_layers = llama_model_n_layer(meta_model);
      llama_model_free(meta_model);
    }
    if (out_total_layers != nullptr) *out_total_layers = total_layers;

    int32_t target_layers = 0;
    if (!force_cpu && selected_dev != nullptr) {
      if (gpu_layers == kGpuLayersAll) {
        target_layers = total_layers + 1;
      } else if (gpu_layers == kGpuLayersAuto) {
        ggml_backend_dev_props props{};
        ggml_backend_dev_get_props(selected_dev, &props);
        if (props.memory_free > model_file_bytes + kVramHeadroomBytes) {
          target_layers = total_layers + 1;
        } else if (model_file_bytes > 0 && props.memory_free > kVramHeadroomBytes) {
          const uint64_t budget = props.memory_free - kVramHeadroomBytes;
          const double ratio = static_cast<double>(budget) / static_cast<double>(model_file_bytes);
          target_layers = std::clamp<int32_t>(
              static_cast<int32_t>(std::floor(ratio * static_cast<double>(total_layers))),
              0,
              total_layers);
        } else {
          target_layers = 0;
        }
      } else if (gpu_layers > 0) {
        target_layers = std::min(gpu_layers, total_layers + 1);
      }
    }

    const int32_t step = std::max(1, total_layers / 6);
    int32_t attempt_layers = target_layers;

    while (true) {
      auto engine = std::make_unique<AiEngine>();
      auto model_params = llama_model_default_params();
      ggml_backend_dev_t devices[2] = {nullptr, nullptr};
      if (selected_dev != nullptr && attempt_layers > 0) {
        devices[0] = selected_dev;
        model_params.devices = devices;
        model_params.split_mode = LLAMA_SPLIT_MODE_NONE;
        model_params.n_gpu_layers = attempt_layers;
      } else {
        model_params.n_gpu_layers = 0;
      }

      engine->model = llama_model_load_from_file(model_path_utf8, model_params);
      if (engine->model != nullptr) {
        auto context_params = build_context_params(true);
        context_params.abort_callback = should_abort;
        engine->context = llama_init_from_model(engine->model, context_params);
        if (engine->context == nullptr) {
          auto fallback_params = build_context_params(false);
          fallback_params.abort_callback = should_abort;
          engine->context = llama_init_from_model(engine->model, fallback_params);
        }
      }

      if (engine->model != nullptr && engine->context != nullptr) {
        if (selected_dev != nullptr && attempt_layers > 0) {
          ggml_backend_dev_props props{};
          ggml_backend_dev_get_props(selected_dev, &props);
          const char* label = (props.description != nullptr && props.description[0] != '\0')
              ? props.description
              : props.name;
          set_cstr(active_device_output, active_device_capacity, label != nullptr ? label : "GPU");
          if (out_offloaded_layers != nullptr) {
            *out_offloaded_layers = std::min(attempt_layers, total_layers);
          }
        } else {
          set_cstr(active_device_output, active_device_capacity, "CPU");
          if (out_offloaded_layers != nullptr) *out_offloaded_layers = 0;
        }
        return engine.release();
      }

      if (gpu_layers == kGpuLayersAuto && attempt_layers > 0) {
        attempt_layers = std::max(0, attempt_layers - step);
        continue;
      }

      if (engine->model == nullptr) {
        throw std::runtime_error(
            attempt_layers > 0
                ? "Could not load the GGUF model onto the selected GPU. Try Auto or fewer GPU layers."
                : "llama.cpp could not load the GGUF model.");
      }
      throw std::runtime_error(
          attempt_layers > 0
              ? "Not enough GPU memory to initialize the inference context. Try Auto or fewer GPU layers."
              : "llama.cpp could not create an inference context.");
    }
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

void* memo_ai_create(
    const char* model_path_utf8,
    char* error,
    int32_t error_capacity) {
  return memo_ai_create_with_config(
      model_path_utf8,
      "auto",
      kGpuLayersAuto,
      nullptr,
      nullptr,
      nullptr,
      0,
      error,
      error_capacity);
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
        "You are Memo, a private second-brain diary assistant. "
        "Answer personal questions strictly from the provided local records, "
        "never inventing facts, activities, people, or dates. "
        "Use the provided system date/time and distinguish occasion dates "
        "(when events happened) from recorded dates (when notes were written). "
        "Cite supporting records inline like [S1], [S2]. "
        "Say clearly when records lack enough detail.",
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

    // Reuse KV cache entries for the matching prompt prefix (such as the static system prompt).
    auto* memory = llama_get_memory(context);
    size_t prefix_len = 0;
    const size_t max_prefix = std::min(engine->cached_tokens.size(), tokens.size() - 1);
    while (prefix_len < max_prefix &&
           engine->cached_tokens[prefix_len] == tokens[prefix_len]) {
      ++prefix_len;
    }
    if (prefix_len > 0) {
      if (!llama_memory_seq_rm(memory, 0, static_cast<llama_pos>(prefix_len), -1)) {
        llama_memory_clear(memory, true);
        prefix_len = 0;
      }
    } else {
      llama_memory_clear(memory, true);
    }
    engine->cached_tokens.clear();

    BatchScope batch_scope(llama_batch_init(kBatchSize, 0, 1));
    auto& batch = batch_scope.batch;
    if (batch.token == nullptr || batch.pos == nullptr ||
        batch.n_seq_id == nullptr || batch.seq_id == nullptr ||
        batch.logits == nullptr) {
      throw std::runtime_error("Could not allocate an inference batch.");
    }

    g_cancel_requested.store(false, std::memory_order_relaxed);
    for (size_t offset = prefix_len; offset < tokens.size();
         offset += static_cast<size_t>(kBatchSize)) {
      const int32_t chunk = static_cast<int32_t>(std::min(
          static_cast<size_t>(kBatchSize), tokens.size() - offset));
      for (int32_t i = 0; i < chunk; ++i) {
        const size_t token_index = offset + static_cast<size_t>(i);
        batch.token[i] = tokens[token_index];
        batch.pos[i] = static_cast<llama_pos>(token_index);
        batch.n_seq_id[i] = 1;
        batch.seq_id[i][0] = 0;
        batch.logits[i] = (token_index + 1 == tokens.size());
      }
      batch.n_tokens = chunk;
      const int32_t prompt_result = llama_decode(context, batch);
      if (prompt_result != 0) {
        if (g_cancel_requested.load(std::memory_order_relaxed)) return 2;
        throw std::runtime_error("llama.cpp could not evaluate the diary prompt.");
      }
    }

    SamplerScope sampler_scope(
        llama_sampler_chain_init(llama_sampler_chain_default_params()));
    auto* sampler = sampler_scope.sampler;
    if (sampler == nullptr) {
      throw std::runtime_error("Could not initialize the local sampler.");
    }
    llama_sampler_chain_add(sampler, llama_sampler_init_greedy());

    std::vector<llama_token> session_tokens = tokens;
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
      session_tokens.push_back(token);
    }

    if (g_cancel_requested.load(std::memory_order_relaxed)) return 2;
    engine->cached_tokens = std::move(session_tokens);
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
