# 随包模型与推理库

全部模型使用 ONNX（跨平台神经网络文件格式），通过微软 ONNX Runtime 的 CPU 执行器运行。安装包内包含推理所需的完整权重。Android 首次使用某一模式时，将所需文件流式写入应用缓存，以后可复用。

| 用途 | 原始模型与发行版本 | 应用内文件 |
| --- | --- | --- |
| 六声部 | Meta HT-Demucs `htdemucs_6s`，StemSplit 的半精度权重导出，提交 `49df9b6989cf2150840ea65b0bef77a2e471b678`。[训练方](https://github.com/facebookresearch/demucs) · [导出版本](https://huggingface.co/StemSplitio/htdemucs-6s-onnx/tree/49df9b6989cf2150840ea65b0bef77a2e471b678) | demucs-6s.onnx |
| 五声部 | Deezer Spleeter v1.4.0 的 5stems，采用预归一化的五路输出，版本 `spleeter-5stems-onnx-v1`。[原始项目](https://github.com/deezer/spleeter) · [导出与校验和](https://github.com/matthewbae/spleeter-onnx-models/releases/tag/spleeter-5stems-onnx-v1) | vocals、bass、piano、other、drums.onnx |
| 拍点和首拍 | CPJKU Beat This! small0，采用 nilsbc 的 ONNX 导出与对应的 128 维对数梅尔频谱前端。[原始项目](https://github.com/CPJKU/beat_this) · [导出版本](https://huggingface.co/nilsbc/beat-this-onnx/tree/0d66b58ee1b3b42ec5e82334949626295f3ed82b) | beat-small.onnx、logmel.onnx |
| 音符与弯音 | Spotify Basic Pitch 的 ICASSP 2022 官方 ONNX 权重。按每个输入窗口的实际起点计时，使用音符、起音、音高轮廓三种输出。[模型目录](https://github.com/spotify/basic-pitch/tree/main/basic_pitch/saved_models/icassp_2022) | basic-pitch.onnx |
| 运行时与设备 | ONNX Runtime 1.23.2 的 Windows x64 原生库取自官方 Python wheel，Android 原生库及 C/C++ 头文件取自官方 AAR。miniaudio 0.11.23 提供设备输入、播放、重采样与 MP3/WAV/FLAC 解码。[Windows 发行](https://pypi.org/project/onnxruntime/1.23.2/) · [Android 发行](https://central.sonatype.com/artifact/com.microsoft.onnxruntime/onnxruntime-android/1.23.2) · [miniaudio](https://github.com/mackron/miniaudio/tree/0.11.23) | native/vendor、android/app/src/main/jniLibs |

## SHA-256

六声部导出的窗口长度固定。构建脚本 `tool/optimize_demucs.py` 预计算逆短时傅里叶变换的窗函数叠加系数，模型节点从 24,819 减到 3,718 个。原始权重文件摘要为 `7ce55792e2231c93fbf92de95f5fd5b3a5e6c89f7db690dfd693e8f1dce56869`。本地以双声道谐波、瞬态和噪声的固定混合输入逐采样比较，六路输出与原导出完全相同。优化版在 Windows CPU 单窗口测试的进程峰值为 2,384 MiB。Android 启动分析前读取系统剩余内存，扣除系统低内存预留后若不足 3,000 MiB，则使用五声部。

在项目目录运行 `Get-FileHash assets/models/*.onnx` 可以复核文件内容。

~~~
2c3c1d144bfa61ad236e92e169c13535c880469a12a047d4e73451f2c059a0ec  basic-pitch.onnx
2a1cf4a91166a3a1c053d9a466fa9b28bdf45106b872f711825f2bcd3080811d  demucs-6s.onnx
a06adb692990dd3bb9aabf1cf3068b93036d1f6ae1aba68dc59a2d2230fdc650  bass.onnx
6f9343d65b5d56ba27d4dc0d5df026304c4437802b90d60e615063e56c7d87fe  drums.onnx
9638fb7dbc8a3bdcf28d68dd1a4c0bf57d5af339d434f9ccd53d6f0c0744b039  other.onnx
0c11f8124dc5dfe60229dd8c42c003d195aeae7830c8c7b598a84b29770e2d38  piano.onnx
26b640cfd7f782dbc4a6de0e1f85590ce86529d7c1bff78e4c0fc4551d4d97bd  vocals.onnx
53fda6e96afae7f44d898fa5f020272eda967a92839306bf7a3d0898fb8a0d9a  beat-small.onnx
f5afa499f5a42b05ea89a214561170cd4b76f92d67d3227f7c9833e8d79bbb43  logmel.onnx
~~~
