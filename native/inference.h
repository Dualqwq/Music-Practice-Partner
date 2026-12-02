#pragma once
#define ORT_API_MANUAL_INIT
#include "onnxruntime_cxx_api.h"
#include "shared.h"
#include <array>
#include <vector>
#ifdef _WIN32
#include <windows.h>
#else
#include <dlfcn.h>
#endif

inline Ort::Env& ort_env() {
  static const bool initialized = []() {
#ifdef _WIN32
    auto library = LoadLibraryW(L"onnxruntime.dll");
    auto symbol = library ? GetProcAddress(library, "OrtGetApiBase") : nullptr;
#else
    auto library = dlopen("libonnxruntime.so", RTLD_NOW | RTLD_LOCAL);
    auto symbol = library ? dlsym(library, "OrtGetApiBase") : nullptr;
#endif
    if (!symbol) throw std::runtime_error("ONNX Runtime library is missing");
    auto get_base = reinterpret_cast<decltype(&OrtGetApiBase)>(symbol);
    auto api = get_base()->GetApi(ORT_API_VERSION);
    if (!api) throw std::runtime_error("Incompatible ONNX Runtime version");
    Ort::InitApi(api);
    return true;
  }();
  (void)initialized;
  static Ort::Env env(ORT_LOGGING_LEVEL_ERROR, "xianyin");
  return env;
}

class Model {
  Ort::Session session{nullptr};
  std::vector<std::string> input_names, output_names;
 public:
  explicit Model(const std::filesystem::path& path) {
    auto& env = ort_env();
    Ort::SessionOptions options;
    options.SetIntraOpNumThreads(2);
    options.SetInterOpNumThreads(1);
    options.DisableCpuMemArena();
    options.AddConfigEntry("session.intra_op.allow_spinning", "0");
    options.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
    session = Ort::Session(env, path.c_str(), options);
    Ort::AllocatorWithDefaultOptions allocator;
    input_names.push_back(session.GetInputNameAllocated(0, allocator).get());
    for (size_t i = 0; i < session.GetOutputCount(); ++i)
      output_names.push_back(session.GetOutputNameAllocated(i, allocator).get());
  }
  std::vector<Ort::Value> run(float* data, size_t count, std::initializer_list<int64_t> shape,
                              std::vector<const char*> requested = {}) {
    auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    auto tensor = Ort::Value::CreateTensor<float>(memory, data, count, shape.begin(), shape.size());
    const char* input = input_names.front().c_str();
    if (requested.empty()) for (auto& name : output_names) requested.push_back(name.c_str());
    return session.Run(Ort::RunOptions{nullptr}, &input, &tensor, 1, requested.data(), requested.size());
  }
};
