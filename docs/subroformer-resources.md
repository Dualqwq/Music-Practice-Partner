# SubRoFormer 四轨 Base 的空间与三分钟歌曲耗时

本机 Intel Core Ultra 7 258V 用四个 CPU 线程分离三分钟歌曲，单次实测 **1 小时 3 分 51 秒**。使用的权重文件占 **207.35 MB**，保存四条分轨另需 **276.48 MB**，执行期间进程峰值物理内存为 **1.75 GB**。

## 模型和音频占用

本项目对照实验使用原版 Base。一个权重文件即可同时分出人声、贝斯、鼓和其他乐器。2026 年 11 月 25 日，从作者的 Hugging Face 仓库固定版本读取了文件总字节数和存储对象摘要，两者均与作者的发布记录一致。[Hugging Face 文件元数据](https://huggingface.co/api/models/archimickey/SubRoformer/tree/1c74b2c1bae0abb2b076165149275b7ce025752e/checkpoints) · [作者发布记录](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/docs/checkpoints.md#original-base-fp16-inference-copy)

| 权重保存精度 | 精确字节数 | 十进制 MB | 二进制 MiB |
| --- | ---: | ---: | ---: |
| FP16（16 位浮点） | 207,349,744 | 207.35 | 197.74 |
| FP32（32 位浮点） | 414,655,864 | 414.66 | 395.45 |

本地使用的 FP16 权重与作者公布的 SHA-256 一致，配套配置文件另占 3,095 字节。弦准 1.7.2 的 Windows 和 Android 安装包随附 Spleeter 与 Demucs 分轨模型，项目把 SubRoFormer 单独下载用于对照实验。[发布权重校验值](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/docs/checkpoints.md#original-base-fp16-inference-copy) · [弦准分轨模型清单](models.md)

两份文件可择一使用。以上仅计算模型文件，安装推理引擎和运行时内存另计。如果还要像官方命令行程序那样保存全部四条 48 kHz、双声道、32 位浮点 WAV，三分钟的采样数据为 `180 × 48,000 × 2 × 4 字节 × 4 轨 = 276,480,000 字节`，约 276.48 MB，另加少量文件头。[作者的音频写出代码](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/subroformer/inference/engine.py#L371-L389)

## 本机 Windows CPU 测速

取公开数据集 MUSDB18-HQ 中 AM Contra 的流行舞曲《Heart Peripheral》，截取原始立体声混音开头整整 180 秒。输入为 44.1 kHz、16 位 WAV，共 7,938,000 帧，文件大小 31,752,044 字节，SHA-256 为 `cc0c905a98f4e18c01e941d75f1b9e5156aac9e8b722977256f1666aee321d36`。SubRoFormer 作者在显卡上测试过同一录音的完整版。[曲风与原始多轨](https://www.cambridge-mt.com/ms3/mtk/#AMContra) · [公开录音归档](https://zenodo.org/records/3338373) · [作者使用的曲目](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/docs/validation.md#musdb18-hq-full-song-precision-check)

| 本机测量项 | 180 秒歌曲的实测结果 |
| --- | ---: |
| 导入依赖、准备音频并加载模型 | 37.43 秒 |
| 运行全部 357 窗并连续写出四轨 | 3,793.91 秒 |
| 从脚本启动到四个文件关闭 | **3,831.37 秒（63 分 51 秒）** |
| 每秒音频对应的处理时间 | 21.29 秒 |
| Windows 进程的峰值物理内存（峰值工作集） | 1,745,342,464 字节（1.75 GB，1.63 GiB） |
| 四个输出文件合计（含文件头） | 276,480,352 字节（276.48 MB） |

四轨逐一重新读取，每条均有 8,640,000 帧、48 kHz、双声道，长度 180.000 秒，采样值全部有限且包含有效信号。每个 WAV 文件占 69,120,088 字节。半精度权重与四条输出共占 483.83 MB，连同本次的输入 WAV 和配置文件共占 515.59 MB。Python 解释器和共享依赖另计。以上用时仅覆盖歌曲分轨，音符和小节识别是后续环节。

测量环境为 Windows 11、Intel Core Ultra 7 258V、PyTorch 2.13.0+cpu。沿用项目上次评测的四个算子内线程、一个算子间线程、每批一窗及相同的 Base FP16 权重。官方推理函数将音频重采样至 48 kHz，以 FP32 计算并逐窗写出四条立体声 WAV。计时从本地 Python 脚本开始运行到全部文件关闭，包含导入依赖、重采样、载入模型和写盘。准备测试曲段以及之后重新读取输出的校验时间另计。[项目原有测量设置](separation-benchmark.md#三种推理路径) · [原版文件分轨实现](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/subroformer/inference/engine.py#L301-L391)

上一次 20 段短片测试中，每个 5.5 秒片段有 8 个推理窗口，本机耗时中位数为 91.02 秒。180 秒需 357 窗，因此按窗数外推为 `91.02 × 357 / 8 ≈ 4,062 秒`，约 67 分 42 秒。该估计沿用当时已加载模型的片段计时。[逐段计时原始数据](separation-results.csv)

本次从 PowerShell 启动。首次推理时，PyTorch 的可选原生扩展报告未找到 Visual C++ 编译命令 `cl`。作者的子带移频代码会在原生算子不可用时使用 PyTorch 实现。[CPU 扩展加载](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/subroformer/frontend/subband/dsp3/cpu_kernel.py#L13-L43) · [移频实现选择](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/subroformer/frontend/subband/dsp3/utils.py#L88-L116)

## 作者测得的整曲耗时

截至核查日，作者预印本与固定版仓库中可核对的整曲测速为 210.106 秒的《Heart Peripheral》，没有找到恰好 180 秒的直接计时。作者用一张 NVIDIA RTX 4090 和同一份原版 Base 权重，以三种计算精度分轨。下表以命令行总耗时除以音频时长，得到端到端实时系数（RTF），再用它估算三分钟的耗时。该计时含模型加载、分轨和写出四条音轨，评分时间另计。作者桌面界面显示的 RTF 只计分轨阶段。[作者的逐精度计时](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/docs/validation.md#musdb18-hq-full-song-precision-check) · [桌面程序的 RTF 口径](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/app/README.md#L120-L124) · [模型论文](https://arxiv.org/abs/2611.08130)

| RTX 4090 计算精度 | 作者实测 210.106 秒音频 | 据此计算的 RTF | 推算 180 秒音频 |
| --- | ---: | ---: | ---: |
| FP32 | 41.142 秒 | 0.1958 | 35.2 秒 |
| BF16（另一种 16 位浮点格式） | 27.883 秒 | 0.1327 | 23.9 秒 |
| FP16 | 27.897 秒 | 0.1328 | 23.9 秒 |

作者的整曲测试采用每声道 48,000 Hz、每窗 96,000 个采样点（2 秒）、步长 24,000 个采样点（0.5 秒），每批一个窗口。固定版代码按输入长度计算窗口数并重叠相加。180 秒需要 357 个窗口，5.5 秒短片需要 8 个。短片计时外推时应按窗口数并单独考虑固定开销。[Base 配置](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/subroformer/configs/sbroformer_base_4stem.yaml#L1-L5) · [窗口计算及合成代码](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/subroformer/inference/engine.py#L166-L209)

官方桌面源码面向 macOS、Windows 和 Linux，其 PyTorch 推理可选 CPU、NVIDIA CUDA 或苹果 MPS。该版本没有 Intel Arc 的 XPU 推理路径。作者的公开报告及本项目均缺少 Android 真机运行这一模型的三分钟计时。[桌面支持范围](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/app/README.md#L48-L60) · [设备选择源码](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/subroformer/inference/engine.py#L34-L45)
