# 云端识谱和歌曲分析的选型与验收

截至 2026 年 11 月 25 日，DeepSeek Flash 可以直接读简谱照片，也能复核从实际歌曲生成的频谱图与分轨候选。现有 Gemini 4 Carbon 通道还可以接收真实音乐片段并返回带时间的候选。Google 将该型号列为付费模型。设备直接测量逐帧频率和泛音强度，由音乐专用模型估计小节首拍与音符边界。两张照片已完成本地与 DeepSeek 在线复核的分别验收。弦准 1.4.0 对两页所得谱稿的音高与时值正确率分别为 99.68% 和 98.88%。本地分别标出 6/312、7/357 处待核，另外支持用单音放大裁片复查云端的具体分歧。[逐页对照与参考谱来源](score-acceptance.md) [DeepSeek 的输入类型](https://api-docs.deepseek.com/zh-cn/api/list-models/) · [Gemini 输入能力与计费](https://aistudio.google.com/docs/models/gemini-4-carbon) · [音乐音高感知基准 PitchBench](https://arxiv.org/abs/2605.26176)

## 服务与调用协议

| 选择 | 媒体与可用条件 | 适合承担的工作 |
| --- | --- | --- |
| DeepSeek `deepseek-flash` | 当前由 DeepSeek-V4.1-Flash-1017 提供服务。输入为文字、图片，输出为文字，支持 JSON 模式。Pro 当前只支持文本输入。 | 高清裁片逐音识谱，依据本地声部候选及其时间、音高与小节证据标出歧义。[图像理解](https://api-docs.deepseek.com/zh-cn/guides/vision/) · [型号与价格](https://api-docs.deepseek.com/zh-cn/quick_start/pricing/) |
| Gemini `gemini-4-carbon` | 11 月 10 日正式发布，稳定型号。可输入图像、音频和文本，输出文本及符合给定模式的 JSON。`gemini-4-hydrogen` 于 11 月 12 日正式发布，是可比较的速度、成本选项。 | 读全页结构，按小节读图，分析真实音频片段并提出待核对的分歧。[Carbon](https://aistudio.google.com/docs/models/gemini-4-carbon) · [Hydrogen](https://aistudio.google.com/docs/models/gemini-4-hydrogen) · [发布时间](https://aistudio.google.com/docs/changelog) |
| Claude `claude-opus-5-5` | 官方支持文字和图片输入。可提交图片裁片并要求返回结构化结果。`claude-sonnet-5-5` 可作为另一个经评测后选择的型号。 | 重读密集行、八度点、连线与时值线，输出候选及在裁片上的位置。Claude 的 Messages 接口接受文本与图像，歌曲音频走支持音频的通道。[型号与输入类型](https://platform.claude.com/docs/en/models/overview) · [图片接口](https://platform.claude.com/docs/en/build-with-claude/vision) |
| 音乐专用云服务 | Klangio 的开发者接口支持分轨、人声及指定乐器转谱、拍点和小节首拍，须向服务方申请接入。MuScriptor 也可以在自有服务器推理，代码和权重采用不同许可，权重限非商业用途。 | 针对歌曲获取可复查的声部、音符和时间轴。商业 API 的公开功能目录没有给出在二胡练习素材上达到目标的测评。[Klangio 开发者文档](https://api-docs.klang.io/) · [MuScriptor 的部署与许可](https://github.com/muscriptor/muscriptor) |

**DeepSeek REST。** 向 `POST https://api.deepseek.com/chat/completions` 发送 JSON，并在 `Authorization` 请求头中传入 Bearer 密钥。模型名取 `deepseek-flash`。用户消息的 `content` 数组放提示词和图片，图片块为 `{"type":"image_url","image_url":{"url":"data:image/png;base64,…","detail":"high"}}`。设置 `response_format = {"type":"json_object"}`，提示词包含 `json` 字样和期望结构的示例，预留足够的 `max_tokens`。读取 `choices[0].message.content`，检查结束原因、去除空白后解析，再校验字段、时值、坐标与候选编号。官方说明，结束原因为 `stop` 时仍可能只得到空白，`length` 则可能截断。两种情形均应保留原始草稿，提示重试。[官方 REST 样例](https://api-docs.deepseek.com/zh-cn/guides/vision/) · [JSON 输出](https://api-docs.deepseek.com/zh-cn/guides/json_mode/) · [接口字段](https://api-docs.deepseek.com/zh-cn/api/create-chat-completion/)

Flash 接收 JPEG、PNG、GIF、WebP。内联请求体上限 48 MiB，单图上限 32 MiB。每张图片最多折算 1024 个视觉 token（模型计量输入的单位），大图会在进入模型前按比例缩小。即使设为 `high`，密集谱页也宜按行或小节裁片，保留上下的八度点与时值线。按人民币每百万 token 计费，缓存命中输入、未命中输入、输出三项在闲时分别为 0.02、1、4 元，在高峰分别为 0.04、2、8 元。高峰为北京时间周一至周五 09:00–12:00、14:00–18:00，中国法定节假日除外。每张裁片和复核产生的输出都计入用量。[图像缩放与限制](https://api-docs.deepseek.com/zh-cn/guides/vision/) · [官方计费表](https://api-docs.deepseek.com/zh-cn/quick_start/pricing/)

**Gemini REST。** 服务端以 `x-goog-api-key` 请求 `POST https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent`。在 `contents[].parts` 放提示文字及 `inlineData`，后者的 `mimeType` 和 `data` 分别为真实媒体类型及其 Base64 数据。原始 REST 的当前结构化示例使用 `generationConfig.responseFormat.text`，其中 `mimeType` 取 `APPLICATION_JSON`，`schema` 放 JSON Schema。读取已正常结束候选的 `content.parts` 中的文本，再解析和校验。可针对单次请求设置顶层 `store = false` 覆盖项目日志设置。大媒体可用 Files API，文件有独立的删除操作与 48 小时存储期。识谱可为裁片指定较高图像分辨率，音频以固定速率编码。[图片请求](https://aistudio.google.com/docs/image-understanding?generate-content=true) · [音频请求](https://aistudio.google.com/docs/audio?generate-content=true) · [结构化输出 REST 样例](https://aistudio.google.com/docs/structured-output?generate-content=true) · [请求字段](https://aistudio.google.com/api-reference/generate-content/generate-content) · [文件](https://aistudio.google.com/docs/files) · [媒体分辨率](https://aistudio.google.com/docs/media-resolution)

**Claude REST。** 请求 `POST https://api.anthropic.com/v1/messages`，使用 `x-api-key` 与 `anthropic-version: 2026-10-21`。设置 `model`、`max_tokens`，在用户消息 `content` 里发送 `type: image` 的区块，`source` 包含 `type: base64`、`media_type`、`data`。`output_config.format` 包含 `type: json_schema` 和 `schema`。此版本已移除 `temperature`。收到正常结束的文本区块后解析 JSON，输出截断或拒绝时保留上次结果。[Messages](https://platform.claude.com/docs/en/api/http/messages) · [API 版本](https://platform.claude.com/docs/en/api/versioning) · [结构化输出](https://platform.claude.com/docs/en/build-with-claude/structured-outputs)

账户、地区、配额会影响可用性。弦准 1.5.0 按服务从设备加密存储或环境变量获取用户的密钥。用户打开云端复核并点按相应按钮后，应用才会发送本次选中的素材。DeepSeek 的 `/models` 还可核对 `input_modalities` 中是否包含 `image`。Gemini 的 `/v1beta/models`、Claude 的 `/v1/models` 可查询当前凭据的型号列表，随后可用自制小图单独检查识别请求。未查询凭据、配额及真实调用时，状态应显示为待验证。[DeepSeek 型号查询](https://api-docs.deepseek.com/zh-cn/api/list-models/) · [Gemini 型号查询](https://aistudio.google.com/api-reference/models) · [Claude 型号查询](https://platform.claude.com/docs/en/api/models/list) · [Google 支持地区](https://aistudio.google.com/docs/available-regions) · [Anthropic 支持地区](https://www.anthropic.com/legal/supported-regions)

## 实拍密集简谱与逐项校订

1. 保留原图、拍摄方向和透视校正的逆变换。全页提取调号、拍号、谱行及小节线。对每个小节从校正图裁高清区域，上下留出高低八度点、短时值线和连线，与相邻小节共享边缘。每张裁片携带原图标识、矩形与缩放。Claude 对密集小物体的计数及定位存在误差，官方建议对细目标先裁片。[Claude 视觉限制](https://platform.claude.com/docs/en/build-with-claude/vision) · [坐标与裁图](https://platform.claude.com/docs/en/build-with-claude/vision-coordinates)
2. 请求按阅读顺序返回每个音或休止的位置、音级、升降、八度、时值分数、附点、跨小节延音，以及不确定的**字段**。调号、拍号、弱起另行返回。位置能分到符号时，分别记录数字、八度点、时值线的框。模糊的符号允许空值和可选读法。Gemini 的推荐框为 0–1000 的 `[ymin, xmin, ymax, xmax]`。Claude 的推荐框是模型处理尺寸上的像素 `[x1, y1, x2, y2]`。在服务端统一换算为原图坐标并检验边界。[Gemini 目标检测](https://aistudio.google.com/docs/image-understanding#object-detection) · [Claude 坐标约定](https://platform.claude.com/docs/en/build-with-claude/vision-coordinates)
3. 用坐标与音序合并裁片重叠区，检查丢音、多音、错挂八度点、同音跨小节、每节总拍数以及弱起。给冲突项保留原始裁片、有差异的具体字段和各自证据。用户应能直接修改这个音、增补漏音或删去多音并试听该小节。若两次识别一致却同时漏了整拍，拍数检查仍能发现一部分错误。整节拍数合计正确也可能有两个音的时值互换。简谱专家系统和视觉语言模型论文都记录了音高、八度或节奏解析的失误。[印刷简谱识别验证](https://arxiv.org/abs/2512.14758) · [图像识谱的逐音与重复运行评估](https://www.mdpi.com/2073-431X/15/5/298)
4. 置信度可先用于排序。利用校准集按信号组合分组统计正确比例，例如跨裁片分歧、缺损符号、节拍不合等。阈值用校准集确定后固定，再用不同乐谱的测试集检验。展示实际测得的错误率和自动通过覆盖率，未经校准的模型自评分只显示为待核对提示。[概率校准](https://arxiv.org/abs/1706.04599) · [选择性预测的覆盖率与错误率](https://arxiv.org/abs/1705.08500)

## 真实歌曲

**DeepSeek 歌曲复核。** 当前 Flash 对话接口列出的输入为文字与图像，独立的语音识别接口将语音转为文字。应用在设备上将实际混音转换为带秒数、MIDI 音高编号和 Hz 刻度的频谱图，一并发送本地候选的声部、起止时间、音高、置信度和拍点。模型可更改已有候选的音高、剔除疑似重复候选，并在实测拍点中选择小节首拍。混音频谱显示各频率的能量，分轨归属依赖本地模型。此流程保留原录音在设备上，频谱随候选一起交给所选服务。结果须以带标注的歌曲另行验收。[DeepSeek 模型输入类型](https://api-docs.deepseek.com/zh-cn/api/list-models/) · [语音识别接口](https://api-docs.deepseek.com/zh-cn/guides/asr/) · [图表分析能力](https://api-docs.deepseek.com/zh-cn/guides/vision/)

保留原始立体声用于专业分轨。先用 Demucs 分离人声、贝斯、鼓、其他伴奏，用 Basic Pitch 在适合的分轨估计复音音符，用人声基频模型记录滑音，用 Beat This! 在完整混音上定位首拍。按实际相邻首拍界定小节，以明确的绝对秒数记录跨节音与休止。需要云端复核时，发送有时间原点的疑难短片和相关分轨，校验其候选是否与本地可测的周期、起音和拍点一致。找不到对应关系的结果保留为待听辨。Google 明确说明多声道音频会合为单声道。MuScriptor 的作者在真实录音测试集上报告的严格多乐器音符 F1 最高为 48.2/100，不能据此推导某个云端服务对商业混音有 95% 准确率。[Gemini 音频处理](https://aistudio.google.com/docs/audio#technical-details) · [Demucs](https://github.com/facebookresearch/demucs) · [Basic Pitch](https://github.com/spotify/basic-pitch) · [RMVPE](https://arxiv.org/abs/2306.15412) · [Beat This!](https://github.com/CPJKU/beat_this) · [MuScriptor 表 1](https://arxiv.org/html/2607.08168v1)

## 如何验证超过 95%

- **图片全自动主指标。** 在预先锁定的实拍测试集上，以有序的一对一音符对齐计算 `F1 = 2 × TP / (2 × TP + FP + FN)`。匹配同时要求小节、音高（含调号、升降和八度）、节内起拍与时值（用有理数）正确。判错音计一次多报和一次漏报，未识别音计漏报，整页失败也进入分母。定位单列数字框及符号挂接正确率，例如提前约定框交并比 `IoU ≥ 0.5`。IoU 是预测框与标注框的交集面积除以并集面积。另报整小节全对率，避免大量正确音符掩盖少数不可用小节。[简谱论文对联合 F1 与小节指标的定义](https://arxiv.org/abs/2512.14758)
- **有校订模式。** 分别报告自动通过音符的正确率、自动覆盖率、每百音的人工修订次数、用时，以及修订后整谱的联合 F1。覆盖率可取自动接受且能和人工标注定位一一对应的音符数除以参考音符数，额外检出同时计入误报。仅挑出清晰样本得到的 95% 应写明属于该子集。[选择性预测](https://arxiv.org/abs/1705.08500)
- **歌曲主指标。** 按人声和乐器分别评估。音符必须匹配声部、标准音和起止时间，推荐预注册起音容差 50 ms、止音容差为 50 ms 和时值 20% 两者中的较大者。连续音高另报有声音帧给定音分容差内的比例，以及有声/无声误判。对首拍独立作一对一匹配并报告 F1，可选用 70 ms 的节拍容差。准确识别一个音或一个首拍不代表整小节正确。[音符指标](https://mir-eval.readthedocs.io/stable/api/transcription.html) · [旋律指标](https://mir-eval.readthedocs.io/stable/api/melody.html) · [节拍指标](https://mir-eval.readthedocs.io/latest/api/beat.html)
- **判定范围。** 推荐由两名标注者核对参考谱或声部，预先登记照片光照、倾斜、密度及歌曲编制等分层，按整首曲目划分校准集与盲测集。公布各层页数、歌曲数、音数、失败数及模型版本。对同一曲目的相关音符一起按曲目重采样，报告分数的 95% 置信区间。若把“超过 95%”作为有统计把握的验收条件，应要求预注册主指标的区间下限也超过 0.95。没有相应盲测结果的功能保留为待验证。[指标实现约定](https://mir-eval.readthedocs.io/stable/index.html)
