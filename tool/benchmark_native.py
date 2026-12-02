"""Build a separation-only probe from the app's existing C++ translation unit.

Run on Windows with the same CMake/Visual Studio toolchain as Flutter. The
generated copy lives under .work. Its two hooks tap the retained mono samples
that the app passes to Basic Pitch. The extra iteration exposes the drum model
output using the same filtering as its pitched siblings.
"""
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / "native"
WORK = ROOT / ".work" / "separation" / "probe"


def replace_once(source, old, new):
    if source.count(old) != 1:
        raise RuntimeError(f"native/transcription.cpp has changed: inspect hook {old!r}")
    return source.replace(old, new)


def main():
    WORK.mkdir(parents=True, exist_ok=True)
    cpp = (NATIVE / "transcription.cpp").read_text(encoding="utf-8")
    tap = r'''
#include <iostream>
thread_local std::string xy_error;
std::filesystem::path output_dir;
void tap(int stem, const std::vector<float>& w, int64_t start, int count, int offset) {
  auto file = output_dir / (std::to_string(stem) + ".f32");
  std::ofstream out(file, std::ios::binary | (start ? std::ios::app : std::ios::trunc));
  out.exceptions(std::ios::badbit | std::ios::failbit);
  out.write(reinterpret_cast<const char*>(w.data() + offset), count * sizeof(float));
}
'''
    cpp = replace_once(cpp, "namespace {", tap + "\nnamespace {")
    cpp = replace_once(cpp, "write_beats(models, path, duration, out);", "// No beat analysis during separation scoring.")
    cpp = replace_once(cpp, "std::array<int, 5> map{3, 1, 5, 2, 4}",
                       "std::array<int, 6> map{3, 1, 5, 2, 4, 0}")
    cpp = replace_once(cpp, "s < 5; ++s) {\n      checkpoint();\n      const float* left", 
                       "s < 6; ++s) {\n      checkpoint();\n      const float* left")
    cpp = replace_once(cpp, "s < 4; ++s) {\n        checkpoint();\n        auto wave",
                       "s < 5; ++s) {\n        checkpoint();\n        auto wave")
    call = "transcribe_segment(pitch, notes[s], wave, start / 2,"
    if cpp.count(call) != 2:
        raise RuntimeError("Expected one Basic Pitch call for each separation mode")
    cpp = cpp.replace(call, "tap(s, wave, start / 2,")
    cpp += r'''
int wmain(int argc, wchar_t** argv) {
  if (argc != 5) return 2;
  std::filesystem::path mixture(argv[2]), models(argv[3]);
  output_dir = argv[4];
  std::filesystem::create_directories(output_dir);
  int ok = xy_analyze(mixture.u8string().c_str(), models.u8string().c_str(),
      (output_dir/"status.tsv").u8string().c_str(), std::stoi(argv[1]));
  if (!ok) std::cerr << xy_error << std::endl;
  return ok ? 0 : 1;
}
'''
    (WORK / "probe.cpp").write_text(cpp, encoding="utf-8")
    native = NATIVE.as_posix()
    cache = ROOT / "build/windows/x64/CMakeCache.txt"
    values = {}
    if cache.is_file():
        values = dict(line.split("=", 1) for line in cache.read_text(encoding="utf-8").splitlines() if "=" in line)
    if "CMAKE_GENERATOR_INSTANCE:INTERNAL" not in values:
        raise RuntimeError("Run flutter build windows first so the matching VS toolchain and miniaudio object exist")
    vcvars = Path(values["CMAKE_GENERATOR_INSTANCE:INTERNAL"]) / "VC/Auxiliary/Build/vcvars64.bat"
    target = WORK / "msvc/Release"
    target.mkdir(parents=True, exist_ok=True)
    audio_obj = ROOT / "build/windows/x64/xianyin_audio/xianyin_audio.dir/Release/miniaudio.obj"
    # Disable debug-info generation: this standalone release probe needs no PDB server.
    compiler = ["cl", "/nologo", "/EHsc", "/O2", "/MD", "/std:c++17", "/utf-8", "/bigobj",
                "/DNOMINMAX", "/D_CRT_SECURE_NO_WARNINGS", "/I" + native, "/I" + native + "/vendor",
                "/I" + native + "/vendor/ort", str(WORK / "probe.cpp"), str(audio_obj),
                "/Fe:probe.exe", "/link", "comdlg32.lib", "ole32.lib"]
    batch = target / "compile.cmd"
    batch.write_text('@echo off\nchcp 65001 >nul\ncall "' + str(vcvars) + '" >nul\nif errorlevel 1 exit /b 1\n'
                     + subprocess.list2cmdline(compiler) + "\n", encoding="utf-8")
    subprocess.run(["cmd.exe", "/d", "/c", "compile.cmd"], cwd=target, check=True)
    shutil.copyfile(NATIVE / "vendor/windows/onnxruntime.dll", target / "onnxruntime.dll")
    print(target / "probe.exe")


if __name__ == "__main__":
    main()
