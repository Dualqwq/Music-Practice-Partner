# MiniCPM 离线识别二胡简谱

2026 年 11 月 25 日核查。**适合优先试验的是 MiniCPM-OCR 1.0 Q4_K_M**。Windows 可以用本机 `llama.cpp` 读取谱行，Android 已有同一模型在 ARM64 真机上完全离线解析照片的官方实现。完整移动版模型下载 **1.572 GB（1.464 GiB）**，官方建议 **6 GB 及以上整机内存**。若目标是按图形与文字指令区分连音线、滑音和弓法，则可把 **MiniCPM-V 4.7-1B** 作为通用视觉对照。两款模型在这两张二胡简谱上的逐音、逐线成绩均待实测。[OpenBMB 专用 OCR 项目与发布记录](https://github.com/OpenBMB/MiniCPM-OCR/tree/c21a3ca524263ef8166cb6d350864b10c3056b61) · [官方移动端部署说明](https://github.com/OpenBMB/MiniCPM-V-Apps/blob/4c3c4dde07c605de014d6fda1021a9a56f5db4e8/README.md) · [4.7-1B 模型卡](https://huggingface.co/openbmb/MiniCPM-V-4.7-1B)

## 实际要下载多大

以下按固定修订的仓库文件清单相加，只计运行所选配置需要的权重。GB 按十进制十亿字节计算，GiB 按 1,073,741,824 字节计算。Q4_K_M 是语言模型的混合四位量化格式。视觉投影文件 `mmproj` 包括图像编码器和将图像特征送入语言模型的投影层，读取图片需要同时加载它。F16 表示以 16 位浮点格式存储。[官方模型文件说明](https://github.com/OpenBMB/MiniCPM-V-Apps/blob/4c3c4dde07c605de014d6fda1021a9a56f5db4e8/README.md#part-2-gguf-model-files)

| 配置 | 语言模型／字节 | 视觉投影／字节 | 其他／字节 | 总计／字节 | GB / GiB | 文件清单 |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| MiniCPM-OCR 1.0 Q4_K_M，识别已裁好的谱行 | 529,106,816 | 901,017,536 | 0 | 1,430,124,352 | 1.430 / 1.332 | [官方 GGUF](https://huggingface.co/openbmb/MiniCPM-OCR-1.0-gguf/tree/0133ad8db635210441a55dcf421e25bfb9915142) |
| MiniCPM-OCR 1.0 Q4_K_M，完整页面流程 | 529,106,816 | 901,017,536 | 141,507,124 | **1,571,631,476** | **1.572 / 1.464** | [官方移动应用指定的三个文件](https://huggingface.co/tc-mb/MiniCPM-V-Apps-gguf/tree/2a3a3ddfbfc3d8e98c1070680b2fa98df88c3452/MiniCPM-OCR-1.0) |
| MiniCPM-V 4.7-1B Q4_K_M，官方移动端默认视觉投影 | 672,003,680 | 1,110,117,984 | 0 | 1,782,121,664 | 1.782 / 1.660 | [4.7-1B 文件](https://huggingface.co/openbmb/MiniCPM-V-4.7-1B-gguf/tree/e81247fa2eac0d99e43aeac55da199221959af15) |
| MiniCPM-V 4.7-35B-A3B 标准 Q4_K_M，桌面对照 | 21,166,255,008 | 1,119,575,840 | 0 | 22,285,830,848 | 22.286 / 20.755 | [4.7-35B-A3B 文件](https://huggingface.co/openbmb/MiniCPM-V-4.7-35B-A3B-gguf/tree/adc779c0f3c4936016d7124395ccf260ec696567) |
| MiniCPM-V 4.6 Q4_K_M | 529,101,504 | 1,108,746,944 | 0 | 1,637,848,448 | 1.638 / 1.525 | [4.6 文件](https://huggingface.co/openbmb/MiniCPM-V-4.6-gguf/tree/ac0c3e0252360919973176bf63a2dbffdc67d6bd) |
| MiniCPM-OCR Jev Q4_K_M，另选的复核模型 | 1,274,405,248 | 671,372,416 | 0 | 1,945,777,664 | 1.946 / 1.812 | [Jev 文件](https://huggingface.co/openbmb/MiniCPM-OCR-Jev-gguf/tree/6bd2b4b932bbab92de97cea4cc6a754db96fc848) |

完整 OCR 配置的第三个文件 `PPDocLayoutV3_fix4.onnx` 用于定位文档区域、决定阅读顺序。小节或谱行边界已由应用给出时，可直接运行区域识别。OCR 专用的 4× 视觉投影必须与其语言模型配套。Jev 负责给已有区域识别结果评分，同时保留它和完整 OCR 权重需 **3,517,409,140 字节（3.517 GB / 3.276 GiB）**。部分目录还包含不同量化和原始精度权重，安装时只选一套。OCR 1.0 原始 BF16 权重单文件为 2,600,969,816 字节。[官方区域识别接口](https://github.com/OpenBMB/MiniCPM-OCR/blob/c21a3ca524263ef8166cb6d350864b10c3056b61/docs/SKILL_en.md) · [OCR 原始权重](https://huggingface.co/openbmb/MiniCPM-OCR-1.0/tree/883ca368d17335b9ce5aa6fef4d000ef0684fcaa) · [Jev 的区域复核范围](https://huggingface.co/openbmb/MiniCPM-OCR-Jev)

## 弦准的安装包与运行内存

调研时工作区内的 ARM64 APK 为 258,796,933 字节，Windows x64 安装程序为 228,607,904 字节。给现有安装程序另配完整 OCR 权重后，二者合计传输量分别约 **1.830 GB** 和 **1.800 GB**。这里直接相加当前安装包和未压缩权重，未计新增推理程序的体积。重新构建压缩包时大小会变。已有九个音频 ONNX 文件共 237,768,072 字节，已在原安装包内。可以把 OCR 作为首次启用时下载或从本地复制的模型包，让日常调音与播放继续使用原有下载量。

| 设备 | 可行条件与验证范围 |
| --- | --- |
| 本机 Windows x64 | 读到物理内存 33,810,075,648 字节（31.49 GiB）。OpenBMB 记录的兼容 `llama.cpp` 源码版本为 `7eed6b7`。使用该修订或包含相同实现的版本，将 GGUF 和对应的视觉投影传给本机 `llama-server`，通过绑定在回环地址的图像接口接收谱行。实际速度和峰值工作集需要用目标上下文和图片大小测量。[OpenBMB 已核对的后端](https://github.com/OpenBMB/MiniCPM-OCR/tree/c21a3ca524263ef8166cb6d350864b10c3056b61) · [llama.cpp 多模态服务](https://github.com/ggml-org/llama.cpp/blob/7eed6b7685d2abc32182c0df330812e3848b862f/docs/multimodal.md) |
| Android ARM64 | 官方 demo 将图像推理放在设备上，页面布局检测运行在 ONNX Runtime。建议 OCR 1.0、V 4.6 使用至少 6 GB 整机内存，V 4.7-1B 的官方参考配置为至少 4 GB。推理中还会分配上下文的键值缓存、视觉编码器临时张量及运行库缓冲区。应在目标真机逐页测峰值内存和延迟，尤其要避免与整首歌六轨分离同时争用内存。官方示例面向 64 位 ARM 真机，当前 x86_64 模拟器包需另测。[移动端硬件要求和构建范围](https://github.com/OpenBMB/MiniCPM-V-Apps/blob/4c3c4dde07c605de014d6fda1021a9a56f5db4e8/README.md) |

OpenBMB 对 MiniCPM-OCR 1.0 和 Jev 的代码、文档及模型权重发布 Apache-2.0 许可。MiniCPM-V 4.6 和 4.7-1B 此处所列的官方量化模型也标注 Apache-2.0。随应用再分发时应保留各组件的许可证及适用的 NOTICE，使用的视觉投影、布局模型和运行库要一起列入第三方清单。[OpenBMB 许可证](https://github.com/OpenBMB/MiniCPM-OCR/blob/c21a3ca524263ef8166cb6d350864b10c3056b61/LICENSE) · [4.6 量化模型卡](https://huggingface.co/openbmb/MiniCPM-V-4.6-gguf) · [4.7-1B 量化模型卡](https://huggingface.co/openbmb/MiniCPM-V-4.7-1B-gguf) · [PaddlePaddle 版面模型](https://huggingface.co/PaddlePaddle/PP-DocLayoutV3)

Windows 端的 `llama-server` 提供 `/v1/chat/completions`，请求可在同一条消息内提供图像和文字指令。官方 OCR SDK 对单块文字采用 `Text Recognition:` 提示，完整页面的 JSON 包含布局区域和阅读顺序。训练器还需要把这些结果映射为乐谱音符和连线。Android 端可仿官方示例，令 Kotlin 调用设备内的原生推理库，并将结果返回 Flutter。云服务与电脑都无需参与手机推理。[llama.cpp 多模态接口](https://github.com/ggml-org/llama.cpp/blob/7eed6b7685d2abc32182c0df330812e3848b862f/docs/multimodal.md) · [OpenBMB 区域识别与格式](https://github.com/OpenBMB/MiniCPM-OCR/blob/c21a3ca524263ef8166cb6d350864b10c3056b61/docs/SKILL_en.md) · [官方 Android 工程](https://github.com/OpenBMB/MiniCPM-V-Apps/tree/4c3c4dde07c605de014d6fda1021a9a56f5db4e8/MiniCPM-V-demo-Android)

## 对连音线和简谱的证据

MiniCPM-OCR 的公开验证任务覆盖文字、表格、公式及照片文档。官方公布 Real5-OmniDocBench 综合分 93.68、OCRBench v2 综合分 54.7，两个分数都采用各自的文档评测口径。Jev 给出区域级的 0–1 复核分数，其公开验证对象为文字、公式和表格。官方材料未提供印刷简谱的八度点、时值线、弓法或连线端点准确率。[官方评测说明](https://github.com/OpenBMB/MiniCPM-OCR/tree/c21a3ca524263ef8166cb6d350864b10c3056b61) · [Jev 模型卡](https://huggingface.co/openbmb/MiniCPM-OCR-Jev)

简谱识别的专门对照可参考 OrpheusNet，其处理链分离数字区域及上下符号，然后编码成 MIDI。另一项针对简谱视觉语言流程的原始研究报告，在 10 页各自前 16 个音符上，计八度的音高 F1 为 0.898，按顺序比较的音高符号错误率为 0.150。F1 综合计入漏检和误检，符号错误率计入增、删、改。两项研究均未公布本项目照片的连线起止准确率。[OrpheusNet 原始实现](https://github.com/Akane0721/OrpheusNet) · [简谱逐音研究，第 4.7 节](https://www.mdpi.com/2073-431X/15/5/298)

就这两张实拍谱，建议先让现有谱行和音符定位器输出音符框，保留音符上方的完整弧线，再把有疑点的小节送入 OCR 1.0 和 V 4.7-1B 做盲测。待核条目应指向原图，并能分别确认升降、八度、时值、弧线起止和类型。评价音符使用既有逐页参考；评价连线另建独立人工标注，以起音、止音和类型同时命中为准，跨行或跨小节连线按同一条计。还应分别测两台目标设备的峰值内存、首行延迟和整页耗时。本次核查读取了官方文件元数据，未运行这些模型；现有两页验收数字属于弦准已有识谱流程。[弦准现有照片验收与评分口径](score-acceptance.md)
