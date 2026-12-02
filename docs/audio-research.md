# 二胡练习中的测音、歌曲转谱与图片识谱

调研日期为 2026 年 11 月 25 日。选型建议是让设备直接合成标准音、测二胡单音和泛音，把流行歌交给可区分声部的音乐模型，把图片识别结果交给使用者在试听前校订。下文的分数来自各作者的测试，工程实测应使用独立样本。

## 标准音、基频与泛音

ISO 16 将高音谱表的 A 定为 440 Hz。取十二平均律，若实测基频为 `f`，最近键的编号为 `m = round(69 + 12 × log₂(f / 440))`，标准频率为 `r = 440 × 2^((m − 69) / 12)`。偏差分别为 `f − r` Hz 和 `1200 × log₂(f / r)` 音分。正值表示偏高。二胡常用空弦 D4、A4 的合成目标分别为 293.665、440 Hz。这些是数字频率目标，扬声器实播还受设备采样时钟影响。[ISO 16](https://www.iso.org/standard/3601.html) · [新南威尔士大学音乐声学组的音高换算](https://newt.phys.unsw.edu.au/jw/notes.html) · [二胡演奏家 Lan Tung 对空弦的说明](https://www.lantungmusic.com/erhu/for-composers/)

YIN 从短时波形的重复周期估计基频，即使较强的峰落在第二谐波，仍有机会识别其共同周期。pYIN 为多个候选周期分配概率，再用相邻帧解码，适合有上下文的录音分析。CREPE 是针对单音训练的神经网络，在其噪声实验中表现较好。工程上，实时仪表可采用 YIN、能量门限和短时稳定性判断，保留揉弦的瞬时变化，换弓、静音或无法确定周期时显示待测。[YIN 论文](https://doi.org/10.1121/1.1458024) · [pYIN 论文](https://ieeexplore.ieee.org/document/6853678) · [CREPE 论文](https://arxiv.org/abs/1802.06182)

泛音可以直接从采样值计算。用 Hann 窗降低频谱泄漏，在 `k × f` 处估计各谐波的幅值并按窗增益归一化。H1 是基音，H2 是第一泛音。若以基音为参照，`20 × log₁₀(Aₖ / A₁)` 得到相对分贝，强于基音的谐波可以为正值。若基音太弱，可改用相对满幅或最强谐波的显示，并标明参照。只测量低于采样率一半的谐波，麦克风频响与摆位会影响测得的分布。[SciPy 频谱与窗函数说明](https://docs.scipy.org/doc/scipy/tutorial/signal.html#spectral-analysis)

## 从流行歌混音到逐小节音符

| 允许的计算 | 有依据的方案 | 能支持的结果 |
| --- | --- | --- |
| 常规信号处理 | MELODIA 跟踪最突出的旋律，REPET 利用伴奏重复结构，起音包络与动态规划估计拍点。 | 主旋律候选、拍点、重复伴奏。独奏乐器也可能成为前景，拍点序列还需要判断哪一拍是小节首拍。[MELODIA](https://essentia.upf.edu/reference/streaming_PredominantPitchMelodia.html) · [REPET](https://users.cs.northwestern.edu/~zra446/repet.html) · [librosa 节拍跟踪](https://librosa.org/doc/main/api/generated/librosa.beat.beat_track.html) |
| 专用音乐模型 | Hybrid Transformer Demucs 默认分离人声、贝斯、鼓和其他伴奏。Spotify Basic Pitch 可在单一乐器分轨上输出复音音符和弯音，并提供 ONNX 模型。RMVPE 直接估计混音中的人声基频。 | 按声部显示音符或连续音高。重叠和声、串音和残余鼓声都可能导致多报或漏报。Demucs 的 `other` 应显示为其他伴奏，实验性六轨版本的钢琴表现有限。[Demucs](https://github.com/facebookresearch/demucs) · [Basic Pitch](https://github.com/spotify/basic-pitch) · [RMVPE 论文](https://arxiv.org/abs/2306.15412) |
| 专用拍点模型 | Beat This! 同时输出普通拍点和小节首拍。作者提供约 78 MB 主模型和约 8.1 MB 小模型，可在计算机 CPU 上运行。 | 可按相邻首拍划分实际小节，将音符的起止时间与每个小节求交。弱起、漏拍、无明显节奏和自由速度仍需复核。若用固定拍号分组，应让用户知道首拍与拍号需要核对。[模型与推理接口](https://github.com/CPJKU/beat_this) · [作者的评估](https://arxiv.org/abs/2407.21658) |

更大的专业转谱模型已能直接处理整首混音。2026 年 MuScriptor 在作者的真实录音测试集上，严格要求乐器、音高和起止均正确的 Multi F1 达 48.2 分，同表的 YourMT3+ 为 21.9 分（满分 100）。其代码使用 MIT 许可，权重使用 CC BY-NC 4.0，下载须登录并接受权重许可。另一个独立的 2025 AMT 挑战使用 76 个约 20 秒的合成片段，每段至多三件乐器，获胜系统 MIROS 的 F1 为 0.5998。这两组测试的音源和指标定义不同。对用户导入的实录流行歌，界面应将音名和归属标作候选。[MuScriptor 表 1](https://arxiv.org/html/2607.08168v1) · [推理与权重要求](https://github.com/muscriptor/muscriptor) · [AMT 挑战结果](https://arxiv.org/abs/2603.27528)

## 文字谱与图片谱

文字谱只需明确定义音高、拍长、休止和速度。以四分音符为一拍时，音符的播放秒数等于 `拍数 × 60 / BPM`，BPM 表示每分钟拍数。MusicXML 以 `divisions` 声明一个四分音符的单位数，以 `duration` 表达时值，对和弦和声部还有各自的时间推进规则。[W3C MusicXML 时值与拍号](https://www.w3.org/2021/06/musicxml40/tutorial/midi-compatible-part/)

印刷五线谱可用 Audiveris 读取页面、识别符号并导出 MusicXML。官方支持范围是常见西方印刷记谱，手写稿和复杂版面需要另行核对。对中文简谱，数字本身只给出音级，还要恢复调号、八度点、时值线、附点与延音。Bu 等人的专家系统结合模板匹配和符号空间关系，在《中国民间歌曲集成》随机抽取的印刷页上，以 233 个音符为验证样本，音符联合 F1 为 0.951，小节长度完全正确率为 84.9%。工程上适合将照片与可编辑的识别文本并排，优先核对调号和每小节拍数。[Audiveris 官方手册](https://audiveris.github.io/audiveris/_pages/handbook/) · [简谱专家系统表 3](https://arxiv.org/abs/2512.14758) · [作者的研究代码](https://github.com/m-july/Renaissance-of-Expert-Systems-Jianpu-OMR-Pipeline)

### 文字编辑页的传统简谱排版

谱面把数字 1–7 放在同一基线上，0 表示休止。高八度的点在数字上方，低八度的点在下方，碰到减时线时给低音点留出下方空间。八分、十六分音符分别用一、两层减时线，右侧单附点增加原时值的一半，横向延音线接续上一音。例如本工程的 `1· 2_ 3 - |` 正好四拍，谱面依次显示右附点的 1、带一条减时线的 2 和延续两拍的 3。读者可以对照附点与八度点的位置区分节奏和音高。[印刷简谱与五线谱对照及符号位置](https://arxiv.org/html/2512.14758v1) · [Jianpu-ly 作者的记谱实例](https://ssb22.user.srcf.net/mwrhome/jianpu-ly.html)

相邻短音可按拍分组画连续减时线，层数仍对应各音自身时值。谱行优先在小节线处换行。先为各小节计算容纳升降号、音符、附点及延音线所需的最小宽度，再按可用宽度分配整节。留白随时值增长，密集短音仍要留出可读和可点按的间距。MuseScore Studio 用类似的最小小节宽度决定一行能容纳哪些小节，时值间距还会受升降号等可见符号约束。[LilyPond 按拍号连符的示例](https://lilypond.org/doc/v2.24/Documentation/notation/beams) · [小节与换行](https://handbook.musescore.org/formatting/systems-and-horizontal-spacing) · [时值与水平间距](https://handbook.musescore.org/formatting/score-size-and-spacing)

谱面选区宜落在完整音符或休止上。把每个音的点、线、数字和延音位置关联到同一段源文字，点按选中该音，文字光标回到对应位置。修改音高或时值后，预览与试听均使用同一次解析的结果。键盘左右移动与触屏点选可共用该音序，待核项也能引导到相同位置。MuseScore 对单音、区间选择及修改选中音高和时值的说明提供了交互依据。[选择音符与范围](https://handbook.musescore.org/basics/selecting-elements) · [编辑音高与时值](https://handbook.musescore.org/basics/editing-notes-and-rests)

## 接入大模型的收益

通用音频大模型直接读频率的收益有限。PitchBench 的 28 项音高任务中，作者报告的平均分是信号处理基线 73.2%、专用神经模型 75.2%、最佳被测音频语言模型 53.9%。这些分数涵盖多项听辨任务，仪表仍应使用采样值计算 Hz 与音分。[PitchBench 论文](https://arxiv.org/abs/2605.26176)

视觉语言模型适合生成可校订的图片简谱草稿。一项 2026 年研究用 Gemini 2.5 Flash 转写简谱，在 10 个有逐音标注的页面上，仅评估每页前 16 个音符，计入八度的音高集合 F1 为 0.898，按顺序计算的平均符号错误率为 0.150。错误集中在八度点和音符拆分。建议将它作为复杂照片的可选识谱途径，让用户核对识别结果后，交由同一确定性合成器按指定速度播放。这个实验与前述印刷简谱试验使用不同样本和判分方式。[简谱视觉语言模型研究第 4.7 节](https://www.mdpi.com/2073-431X/15/5/298)

文中的 F1 是精确率（输出中有多少正确）与召回率（参考答案中找回了多少）的调和平均。检验训练器时，可分别记录已知频率的音分误差、静音误检、弱基音的八度错误、各谐波幅值误差、带声部的音符检出和真实小节首拍误差。合成样本能验证计算，带标注的二胡与流行歌实录才能检验实际练习表现。[mir_eval 的音符评估约定](https://mir-eval.readthedocs.io/stable/api/transcription.html)

## 本次实现

为了让手机独立完成分析，本版在设备上运行两套分轨方式。轻量模式逐个加载 Spleeter 五声部网络，精细模式采用 HT-Demucs 六声部网络。两者后接 Beat This! 与 Basic Pitch，输出按真实时间定位的拍点、候选音符和音高曲线。调音仪直接测量波形，文字谱按拍长合成，谱图在本地识别并允许逐音修改。自然音高测量、逐音定位和完全离线使用的需求共同决定了通用大模型在本版中的取舍。[随包模型、版本和权重校验值](models.md)
