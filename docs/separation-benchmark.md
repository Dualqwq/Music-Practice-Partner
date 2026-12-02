# 弦准与 SubRoFormer 的 20 段实录分轨对照

2026 年 11 月 25 日在同一台 Windows 计算机比较三个分轨器。每个分轨器接收相同的 20 首不同歌曲片段，计算其输出与独立参考声部的差距。本文评价的是供后续识音使用的波形。用于对照的网上曲段、参考轨及外部模型权重只存放在实验目录中。

按每段人声、贝斯、鼓及其他乐器的平均分，弦准精细模式在全部 20 段中超过轻量模式。SubRoFormer 在其中 19 段超过精细模式，处理同样一段 5.5 秒混音的本机耗时中位数约为精细模式的 7.9 倍。

导入长曲时，还要考虑模型和导出的四轨占用多少空间，以及所用设备的分轨速度。[SubRoFormer 空间与三分钟歌曲测速](subroformer-resources.md)

## 实测结果

<!-- run-results -->

| 运行模式 | 人声 | 贝斯 | 鼓 | 其他 | 四轨等权均值 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 轻量五声部 | +10.29 | +7.53 | +8.78 | +5.82 | +8.11 |
| 精细六声部 | +12.82 | +11.56 | +13.14 | +7.51 | +11.26 |
| SubRoFormer | +17.38 | +12.60 | +15.89 | +11.06 | +14.23 |

以上为相较同段原混音的平均改善量（SI-SDRi，单位 dB）。原始分离质量和逐段运行耗时如下。

| 运行模式 | 人声 SI-SDR | 贝斯 | 鼓 | 其他 | 单段耗时中位数 | 20 段累计耗时 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 轻量五声部 | 5.75 | 0.36 | 4.88 | -0.26 | 3.75 秒 | 1 分 18 秒 |
| 精细六声部 | 8.27 | 4.39 | 9.24 | 1.43 | 11.51 秒 | 3 分 57 秒 |
| SubRoFormer | 12.84 | 5.43 | 12.00 | 4.97 | 91.02 秒 | 33 分 13 秒 |

每种模式共 80 个带独立参考的声部输出（20 段 × 4 轨）。**目标占优率**是 SI-SDR 大于 0 dB 的输出比例，表示预测中与指定参考成比例的目标能量高于剩余误差能量。**改善率**是 SI-SDRi 大于 0 dB 的比例，表示分轨比直接使用原混音更接近目标。这两项都不需要逐音标注。

| 运行模式 | 目标占优率 | 相对混音改善率 |
| --- | ---: | ---: |
| 轻量五声部 | 63 / 80（78.75%） | 77 / 80（96.25%） |
| 精细六声部 | 71 / 80（88.75%） | 77 / 80（96.25%） |
| SubRoFormer | 74 / 80（92.50%） | 76 / 80（95.00%） |

同一曲段对四轨等权平均，配对后计算模型间的改善差值。下表区间按整段重抽 10,000 次求百分位数（固定种子 20261125），反映这批样本的差异，不能外推到所有曲风。

| 比较 | 平均差（dB） | 95% 自助区间（dB） | 前者领先曲段 |
| --- | ---: | ---: | ---: |
| 精细六声部 相对 轻量五声部 | +3.15 | +2.58 至 +3.74 | 20 / 20 |
| SubRoFormer 相对 轻量五声部 | +6.13 | +4.73 至 +7.44 | 19 / 20 |
| SubRoFormer 相对 精细六声部 | +2.98 | +1.85 至 +4.11 | 19 / 20 |

### 各曲段的四轨平均 SI-SDRi（dB）

点击曲名可打开此次评分使用的本机 5.5 秒立体声混音。每首的同一目录中还备有独立参考轨 `vocals.wav`（人声）、`bass.wav`（贝斯）、`drums.wav`（鼓）和 `other.wav`（其他）。

| ID | 归档中的录音名 | 轻量五声部 | 精细六声部 | SubRoFormer |
| --- | --- | ---: | ---: | ---: |
| 01 | [Al James - Schoolboy Facination](../.work/separation/tracks/01/mixture.wav) | +9.08 | +13.30 | +16.63 |
| 02 | [AM Contra - Heart Peripheral](../.work/separation/tracks/02/mixture.wav) | +4.56 | +7.89 | +9.91 |
| 03 | [Angels In Amplifiers - I'm Alright](../.work/separation/tracks/03/mixture.wav) | +9.74 | +13.21 | +16.89 |
| 04 | [Arise - Run Run Run](../.work/separation/tracks/04/mixture.wav) | +4.85 | +8.08 | +12.04 |
| 05 | [Ben Carrigan - We'll Talk About It All Tonight](../.work/separation/tracks/05/mixture.wav) | +8.38 | +13.36 | +15.77 |
| 06 | [BKS - Bulldozer](../.work/separation/tracks/06/mixture.wav) | +7.76 | +9.51 | +13.27 |
| 07 | [BKS - Too Much](../.work/separation/tracks/07/mixture.wav) | +11.35 | +14.46 | +18.12 |
| 08 | [Bobby Nobody - Stitch Up](../.work/separation/tracks/08/mixture.wav) | +6.90 | +10.09 | +10.92 |
| 09 | [Buitraker - Revo X](../.work/separation/tracks/09/mixture.wav) | +8.48 | +12.82 | +16.46 |
| 10 | [Carlos Gonzalez - A Place For Us](../.work/separation/tracks/10/mixture.wav) | +6.85 | +7.87 | +10.59 |
| 11 | [Cristina Vane - So Easy](../.work/separation/tracks/11/mixture.wav) | +10.84 | +14.73 | +18.86 |
| 12 | [Detsky Sad - Walkie Talkie](../.work/separation/tracks/12/mixture.wav) | +3.74 | +5.56 | +15.71 |
| 13 | [Enda Reilly - Cur An Long Ag Seol](../.work/separation/tracks/13/mixture.wav) | +9.63 | +15.69 | +20.19 |
| 14 | [Forkupines - Semantics](../.work/separation/tracks/14/mixture.wav) | +10.75 | +13.18 | +14.58 |
| 15 | [Georgia Wonder - Siren](../.work/separation/tracks/15/mixture.wav) | +8.86 | +11.75 | +15.21 |
| 16 | [Girls Under Glass - We Feel Alright](../.work/separation/tracks/16/mixture.wav) | +6.04 | +7.16 | +2.71 |
| 17 | [Hollow Ground - Ill Fate](../.work/separation/tracks/17/mixture.wav) | +5.55 | +6.43 | +9.68 |
| 18 | [James Elder & Mark M Thompson - The English Actor](../.work/separation/tracks/18/mixture.wav) | +9.14 | +12.19 | +13.87 |
| 19 | [Juliet's Rescue - Heartbeats](../.work/separation/tracks/19/mixture.wav) | +7.41 | +11.14 | +12.45 |
| 20 | [Little Chicago's Finest - My Own](../.work/separation/tracks/20/mixture.wav) | +12.21 | +16.70 | +20.81 |

### 应用输出的声部身份

另外保留了应用两种模式的分轨波形，对每条预测同时算其与四条参考轨的 SI-SDR，选分数最高的参考轨并核对声部标签。每条预测独立匹配，不用互斥分配强制得到正确标签。此项只区分四种粗声部，命中率仍不表示音准或逐音正确率。

| 模式 | 人声 | 贝斯 | 鼓 | 其他 | 合计 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 轻量五声部 | 20 / 20 | 18 / 20 | 20 / 20 | 19 / 20 | 77 / 80（96.25%） |
| 精细六声部 | 20 / 20 | 19 / 20 | 20 / 20 | 19 / 20 | 78 / 80（97.50%） |

<!-- end-results -->

每首、每个算法、每个声部的 SI-SDR、原混音得分、二者差值、处理耗时、来源及原始 STEM 文件 SHA-256 均保存在[逐轨 CSV](separation-results.csv)。其中 `lite` 代表轻量五声部，`precise` 代表精细六声部，`subroformer` 代表外部四轨模型。`seconds` 是该模型处理整段所花的时间，在其四个声部行上重复记录。`closest_reference` 和 `closest_si_sdr_db` 记录应用每条输出最接近的参考声部及分数，外部模型只保存了与指定参考的评分，这两列留空。

贝斯出现了相反的结果。第 12 段《Walkie Talkie》中，轻量、精细与 SubRoFormer 的 SI-SDRi 依次为 −1.31、−4.65 和 +15.45 dB。第 16 段《We Feel Alright》中，三者依次为 +2.93、+4.70 和 −15.41 dB。第 04 段《Run Run Run》的“其他”轨出现共同误差，三者依次为 −3.41、−5.40 和 −3.59 dB，均比原混音更偏离参考。

## 数据与使用条件

- SigSep 为 SiSEC18 发布了从每首录音中选出的约 7 秒样本，取自四个声部较活跃的段落。使用作者直接公开的 `MUSDB18-7-STEMS.zip`，发布者 MD5 为 `dc2bdfac5b46ce742bd60009866758a5`。STEM 容器包含原混音及鼓、贝斯、其他乐器和人声的 44.1 kHz 双声道 AAC 参考轨。[公开样本及其生成方法](https://zenodo.org/records/3270814) · [声部顺序与已知标注问题](https://sigsep.github.io/datasets/musdb.html)
- 先限定官方 `test` 分区（50 首），按文件名忽略大小写排序取前 20 首。完整 ZIP 的 MD5 以及选中 20 项的 SHA-256 已逐项核验。部分“7 秒”文件的实际解码长度不足 7 秒，统一取每个文件 0.500–6.000 秒，5.5 秒合计 110 秒。每轨每声道 242,550 个样本。模型分析的是分发版的原混音，参考轨只交给评分器。另将四条参考轨相加，与原混音对齐核算 SI-SDR，20 段的中位数为 27.85 dB，范围为 25.19–34.59 dB。AAC 独立编码、漏音和录音串音会给评分引入误差。活动度筛选也使本组不适于衡量整曲无声段误检。
- 发布者的曲目清单将这 20 首均列为 DSD 来源、Restricted。按官方说明用于学术研究对照，从公开预览读取音频，仅发布指标和来源。曲目由原作者持有相应权利。数据集中其他来源的 CC 许可不适用于本组全部录音。[官方逐曲来源和许可](https://github.com/sigsep/website/blob/master/content/datasets/assets/tracklist.csv) · [原始多轨资源及条件](https://www.cambridge-mt.com/ms/mtk/)
- 外部对照的 SubRoFormer 源码仓库标注 MIT 许可。作者发布权重的 Hugging Face 页面在核查时没有模型卡，未单列权重再分发条件。此次使用固定权重做本机推理。[源码许可](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/LICENSE) · [作者的权重发布页](https://huggingface.co/archimickey/SubRoformer)

## 三种推理路径

| 路径 | 实际输入与输出 |
| --- | --- |
| 弦准轻量五声部（Android 默认） | 读取应用随包的 Spleeter 五个 ONNX 权重。沿用 `native/transcription.cpp` 中的原窗口、五路掩码比值、叠加重建及 2∶1 抽取，截取按原样送入 Basic Pitch 的 22.05 kHz 单声音频。另用同一重建函数读出鼓。钢琴与其他乐器先在波形域相加，与参考的“其他”对齐。[Deezer Spleeter](https://github.com/deezer/spleeter) |
| 弦准精细六声部（Windows 默认） | 使用应用随包的 `demucs-6s.onnx`、343,980 帧窗口、上下文裁切和原有单声道滤波降采样。按本地代码相同的索引取得人声、贝斯、其他、吉他及钢琴，对鼓补取原本未送入音符识别的一路，把其他、吉他、钢琴三路相加。[Meta Demucs](https://github.com/facebookresearch/demucs) · [本项目权重校验值](models.md) |
| SubRoFormer Base | 使用作者公开的四轨模型，提供 48 kHz 立体声输入。调用原版 `load_separator` 和 `separate_audio`，2 秒窗口、0.5 秒步长、单窗口批次、CPU float32 推理。使用训练 1,400,000 次更新的 EMA（指数滑动平均）模型的 FP16 权重副本，载入计算时转为 float32。对齐四类输出后统一为单声道 22.05 kHz。取 Base 的原因是作者论文报告了这一权重对应原版在 MUSDB18-HQ 上的成绩，精度与采样协议不同，论文数字仅作选型依据。[论文及独立基准定义](https://arxiv.org/abs/2611.08130) · [官方推理实现](https://github.com/ArchiMickey/SubRoformer/tree/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02) · [权重与公开校验值](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/docs/checkpoints.md) |

两套应用模式均在 Windows 的同版 ONNX Runtime 1.23.2 CPU 后端运行，共用应用的 C++ 分轨函数及随包权重。探针在音符转录前取出有效窗口内的实际样本，省略节拍和音符转录，仅为每个分轨器补读同一网络已经产生的鼓轨。Android 测的是与手机共用的轻量算法，手机的 ARM 精度与真机耗时还需设备实测。计时设备是 Intel Core Ultra 7 258V。应用模式每段新建进程并加载模型，SubRoFormer 在 20 段间复用已加载的模型。部分曲段曾与其他工作并行运行，温控和调度也影响结果。所列耗时用来估计这一台电脑在本次运行中的等待时间，范围止于音符转录前。

本次 `native/transcription.cpp` 的 SHA-256 为 `93e764f05833aba4a1e4482d0ef25bc6862575e768311355a260aa4288bd43cb`。SubRoFormer 使用 PyTorch 2.13.0+cpu，4 个运算线程，8 个窗口覆盖每条曲段。当前 PyTorch 环境列出的 XPU、CUDA 可用设备均为 0。作者在 MUSDB18-HQ 全部 50 首测试曲上报告，原版 Base 的四轨 museval SDR 均值为 11.5884 dB，优于其感知微调版本，本次据此选用 Base。作者统计的是每首歌各窗 SDR 中位数，再取各曲中位数。本报告单独计算短片段 SI-SDR 与其改善量。原始训练额外用了 500 首内部歌曲，该部分训练数据的逐曲清单没有随权重公开。[作者的两组公开成绩](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/README.md)

2026 年 11 月 5 日发布的 SubRoFormer 预印本中，Base 在表五所列“单个网络同时预测四轨”的系统里均值最高。同表中的 BS-RoFormer L12 使用三个独立网络，并从混音减去三条预测生成“其他”，作者列出的均值为 11.99 dB。这里选用提供固定四轨权重和完整推理代码的 SubRoFormer 做先进单模型对照。两篇论文的训练曲目、训练预算及输出方式均有差异。[SubRoFormer 原文表五](https://arxiv.org/html/2611.08130v1#S5.T5) · [BS-RoFormer 原文](https://arxiv.org/abs/2309.02612)

截至 2026 年 11 月 25 日，本次核查了 SAMI–ByteDance 的原论文及团队提交给 SDX 的系统说明，均未找到与 11.99 dB 配置完全对应的人声、贝斯、鼓三个官方权重下载地址。公开实现 lucidrains 将其链接的权重标为 Roman Solovyev 复训的版本。现有检索证据支持复现公开架构，不能证实该复训权重重现了原论文的三个模型。本次实测的外部模型为 SubRoFormer。[原论文的实验表](https://arxiv.org/html/2309.02612) · [SAMI–ByteDance 挑战赛系统说明](https://sdx-workshop.github.io/papers/Wang.pdf) · [公开实现的复训说明](https://github.com/lucidrains/BS-RoFormer#bs-roformer)

## 评分口径

用参考波形左右声道等权平均后，以多相滤波降至 22.05 kHz。这对应训练器后续转谱接收的单声道音频，评分频带上限为 11.025 kHz，立体声定位另需评测。逐声部去除均值，计算预测波形在参考波形上的投影和剩余误差。SI-SDR 等于投影能量与误差能量之比的十倍常用对数。SI-SDRi 是该声部的 SI-SDR 减去直接把原混音当作此声部时的 SI-SDR。较高表示该声部与参考更接近，负改善表示在此指标上比直接使用混音更差。[SI-SDR 原始论文](https://arxiv.org/abs/1811.02508)

三种算法均覆盖可独立核验的人声、鼓、贝斯和其他这四类。训练器界面提供的钢琴、吉他细分缺少独立真值，归入“其他”。公开片段也没有逐音 MIDI、二胡滑音或真实小节首拍标注，音符准确率需要独立标注的另一批录音。曲目属于 MUSDB 官方测试集，但部分模型的额外训练曲目清单未公开，无法逐首检查训练数据重叠。

## 复现

实验从项目根目录运行，所有音频、外部源码、权重和中间波形均写入 `.work/separation/`。Windows 探针需项目现有 Release 构建中的 miniaudio 对象与对应的 Visual Studio 工具链。Python 需 NumPy、SciPy 及 FFmpeg（可将 imageio-ffmpeg 安装到 `.work/separation/deps`）。SubRoFormer 还需 CPU PyTorch、librosa、soundfile、einops、OmegaConf、huggingface-hub、safetensors、tqdm。项目内生成的探针和评分器分别见[探针构建脚本](../tool/benchmark_native.py)和[数据、推理与评分脚本](../tool/benchmark_separation.py)。

1. 从上列 Zenodo 页将 ZIP 存为 `.work/separation/MUSDB18-7-STEMS.zip`。把 SubRoFormer 官方仓库检出到 `.work/separation/SubRoformer`，代码版本为 `bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02`。下载[作者的 Base 四轨 FP16 权重](https://huggingface.co/archimickey/SubRoformer/blob/1c74b2c1bae0abb2b076165149275b7ce025752e/checkpoints/subroformer_base_4stem_1400000_ema_fp16.safetensors)，保存为 `.work/separation/base-fp16.safetensors`。评分器会核验权重 SHA-256 `1cdcafa9fd84a0a78df71b159c8896040a57d1ab5d6c783154c078952521ad0b`。
2. 准备全新实验工作目录时，按顺序运行下列命令。三个模型的逐段结果支持中断后续跑。

```powershell
python tool/benchmark_native.py
python tool/benchmark_separation.py prepare
python tool/benchmark_separation.py lite
python tool/benchmark_separation.py precise
python tool/benchmark_separation.py subroformer
python tool/benchmark_separation.py export
```
