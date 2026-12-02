# 云端音乐分轨与 Windows、Android 成品软件

核查于 2026 年 11 月 25 日至 26 日。**弦准如果要接入云端转谱，优先评估 Mureka 的音频和 MIDI 双输出。如果重点是低成本取得钢琴、吉他等独立音轨，优先评估 MVSEP 六轨。** 现成软件中，RipX 适合在 Windows 上逐音校对，雅马哈 Extrack 支持 Android 离线分轨和跟练。下列金额按一首恰好三分钟的歌曲及相应输出计算，来自公开费率。[Mureka 接口](https://platform.mureka.cn/docs/api/operations/post-v1-song-stem.html) · [MVSEP 模型与计费倍率](https://mvsep.com/en/credits) · [RipX 逐音编辑](https://hitnmix.com/2024/02/14/ripx-deepremix-for-midi-file-extraction/) · [雅马哈离线说明](https://faq.yamaha.com/jp/s/article/000027678)

## Mureka 分轨并生成音符草稿

公开接口 `POST /v1/song/stem` 接受用户提供的 MP3 或 M4A 链接，也支持最多 10 MB 的内嵌音频数据。明确选择 `audio-separation-2`，可分出最多十二类声部，包括人声、鼓、贝斯、吉他、钢琴、弦乐、合成器、键盘等。响应分别提供 WAV 音轨和 MIDI 的压缩包下载地址。WAV 可试听和测连续音高，MIDI 记录音符的音高与时间，能作为简谱草稿。厂家说明，混音复杂时可能出现串音，实际轨数取决于能识别出的乐器，复杂和弦的 MIDI 仍需校对。[中文接口与返回字段](https://platform.mureka.cn/docs/api/operations/post-v1-song-stem.html) · [厂商对效果的说明](https://www.mureka.ai/knowledge_zh-CN.html)

通过 fal 托管接口使用上述十二轨模型，按歌曲收取 **0.70 美元/首**，三分钟也是 0.70 美元。fal 默认选择的是人声、伴奏两轨模型，价格为 0.20 美元/首。Mureka 中国站可直连，其 FAQ 确认 API 分轨单独付费，国内直连的人民币单价以其平台报价为准。[fal 分模型定价](https://fal.ai/models/mureka/api/song/stem) · [Mureka 中国站计费说明](https://platform.mureka.cn/docs/cn/faq.html)

## MVSEP 六轨与在线 SubRoFormer

MVSEP 可以在网页直接使用，也有开发者 API。选择 **BS Roformer Multi**（编号 63）会一次得到人声、贝斯、鼓、吉他、钢琴和其他乐器六轨。上次评测的 SubRoFormer 在这里也有同系列服务，编号 146 的 **Sub Roformer** 面向人声和伴奏两轨。之前本机测速用的是原作者四轨 Base，输出和配置均不同。网页可直接试听六轨模型的公开样例。[官方模型说明](https://mvsep.com/en/algorithms) · [六轨试听示例](https://mvsep.com/en/demo?algorithm_id=63) · [项目本机四轨实测](subroformer-resources.md)

默认六轨模型的计费倍率为 1。付费队列运行三分钟需要 **3 积分**。按 3 美元买 60 积分折算，每首 **0.15 美元**。按 10 美元买 600 积分折算，每首 **0.05 美元**。平台另有免费队列。API 支持上传文件或传入可读取的链接、查询任务或接收完成回调。队列接口给出的秒数是预计等到任务开始的时间，端到端还要加上传、运算和结果下载。[模型倍率](https://mvsep.com/en/credits) · [免费额度和积分包](https://mvsep.com/en/plans) · [任务与队列 API](https://mvsep.com/en/full_api)

MVSEP 在该六轨模型页面列出的吉他、钢琴 SDR 分别是 **9.05 dB、7.83 dB**，来源为平台各自的乐器评测集。SDR 衡量分离音频中目标信号与误差的比例。弦准关心的音高、起音和小节线正确率，还需要与人工标注逐项核对。[厂商评测表与所用榜单](https://mvsep.com/en/algorithms)

## Music AI（Moises 团队）

Music AI 是 Moises 面向开发者和企业的平台。所有账户均可使用 API。其 Musical Stems 模块分别输出人声、贝斯、鼓、吉他、钢琴、键盘、弦乐、管乐及剩余声部，钢琴和吉他各有独立输出。另有区分原声与电吉他、主唱与和声的模块。[平台说明](https://music.ai/platform/) · [标准分轨模块](https://music.ai/modules/stem-separation/musical-stems/) · [开发者常见问题](https://music.ai/docs/faq/)

按量方案中，钢琴、吉他、人声、鼓及贝斯的标价各为每分钟 0.07 美元。按实际启用的这些收费项目估算，三分钟只取钢琴和吉他约为 **0.42 美元**，五项全取约为 **1.05 美元**。如果工作流另外加入节拍检测，每分钟 0.03 美元，三分钟再加 0.09 美元。报价不含额外编码、其他模块或企业协议折扣。[按模块列出的官方价格](https://music.ai/pricing/)

服务端可以传入限时可读的音频网址，或先用 `GET /v1/upload` 取得上传地址。随后用 `POST /v1/job` 提交工作流名称和输入参数，轮询 `GET /v1/job/{id}`，成功后从 `result` 取回各声部文件网址。官方参考列出排队、开始和完成时间。核查到的文档没有给出三分钟五声部的固定总时长。[接口及请求、结果示例](https://music.ai/docs/api/reference/)

按量方案列出 48 小时临时存储。服务条款第 7 条约定，训练或微调使用客户内容需要客户书面授权或电子选择同意。第 3 条将免费试用限定于内部评估。对公众开放的产品可与服务方在订单中明确授权范围及可用性约定。[存储及企业方案](https://music.ai/pricing/) · [服务条款](https://music.ai/terms/)

## AudioShake

AudioShake 提供可自助获取密钥的开发者接口，也有可直接使用的 Studio。官方模型目录把 `piano` 定义为原声钢琴，`keys` 覆盖更广的键盘乐器。`guitar` 提取全部吉他，还可分别指定 `guitar_acoustic` 和 `guitar_electric`。人声、主唱、和声、鼓、贝斯、弦乐和管乐均有单独目标。[模型目录](https://developer.audioshake.ai/models) · [钢琴与吉他模型的官方说明](https://audioshake.ai/post/audioshake-releases-five-new-music-instrument-stems) · [AudioShake Studio](https://studio.audioshake.ai/)

音乐声部按输入时长和所选目标计费，每个上述目标每分钟消耗 1 积分，不满一分钟向上取整。三分钟选钢琴和全部吉他是 **6 积分**，再加人声、鼓和贝斯共 **15 积分**。另加 `residual` 以取得扣除所有已选目标的剩余音频，共 **18 积分**。开发者计费页公开积分消耗，美元单价需在控制台或向销售询价。[官方计费规则](https://developer.audioshake.ai/billing) · [各模型及剩余轨的积分](https://developer.audioshake.ai/models)

新集成使用 Tasks API，它已取代旧版 Jobs API。通过 `POST /assets` 上传本地文件，或直接提供可读取的音频网址。调用 `POST https://api.audioshake.ai/tasks`，在 `targets` 中一次提交多个模型和各自输出格式，再通过轮询或回调取得每个声部的 WAV、FLAC 等文件。供应商说明多数任务耗时数秒至数分钟，取决于音频长度、目标数量和队列。上传的资源 72 小时后到期，下载链接一小时后到期，可重新读取任务刷新链接。[新接口与示例](https://developer.audioshake.ai/quickstart) · [迁移说明](https://developer.audioshake.ai/migrating-from-jobs) · [处理时间与文件有效期](https://developer.audioshake.ai/faq)

Disney Music Group 已公布采用 AudioShake 从缺少原始分轨的曲库录音提取乐器声部。厂商还提供练习应用的接入示例。公开订阅协议对客户内部用途有约定，面向终端用户发布时应核对订单授予的集成范围。[迪士尼音乐集团合作说明](https://audioshake.ai/case-studies/disney) · [练习应用集成指南](https://developer.audioshake.ai/build-practice-apps) · [主订阅协议](https://audioshake.ai/terms)

## LALAL.AI 按目标乐器提取

LALAL.AI 的网页和商业 API 适合单独提取一件乐器，例如获得“钢琴”和“去钢琴伴奏”一对文件。它按输入时长乘以分离类型数扣减分钟额度。例如三分钟歌曲分别提取钢琴、鼓、人声三种目标，消耗 **9 个额度分钟**。这里的分钟是计费用量，实际等待时间取决于队列。[商业接口](https://www.lalal.ai/business-solutions/) · [计费示例及队列说明](https://www.lalal.ai/guides/faq/)

## 可直接使用的成品

| 软件 | 平台与处理方式 | 对练琴或制谱的用途 |
| --- | --- | --- |
| **Yamaha Extrack** | Android、iOS，可在设备上离线分离已保存的歌曲 | 免费版每月五首，分人声、鼓、贝斯和其他四轨。付费版最多七轨，加入吉他、钢琴和铜管。可以调节各轨音量、变速、按小节跳转和区间循环，适合拿手机直接跟练。[方案与练习功能](https://www.yamaha.com/en/news_release/2025/25091801/) · [具体乐器表](https://www.yamaha.com/ja/news_release/2025/25031801/) · [离线说明](https://faq.yamaha.com/jp/s/article/000027678) |
| **RipX DAW / DAW PRO** | Windows、macOS，商业桌面软件，提供 21 天试用 | 导入混音后可逐层试听，查看音符，删除误识别的泛音，调整音高，导出选中声部的 MIDI 供记谱软件使用。基础版已经支持这条工作流程。适合为二胡练习手工核准主旋律。[官方操作示例](https://hitnmix.com/2024/02/14/ripx-deepremix-for-midi-file-extraction/) · [购买、试用与系统要求](https://buy.hitnmix.com/) |
| **Steinberg SpectraLayers Pro 13** | Windows、macOS，可独立运行的专业频谱编辑软件 | “Unmix Song”可分人声、鼓、贝斯、吉他、钢琴、萨克斯及铜管组合、其他七类，支持按频谱修整串音并分别导出音轨。购买时留意版本，Elements 的该功能限于提取人声。[Pro 13 分轨手册](https://download.steinberg.net/downloads_software/SpectraLayers_13/help/Pro/_unmix_song.html) · [版本对照](https://download.steinberg.net/downloads_software/SpectraLayers_13/help/Elements/_spectralayers_editions_comparison.html) · [独立编辑与系统支持](https://www.steinberg.net/spectralayers/) |
| **Moises App** | Android、Windows、网页等，歌曲分离在云端完成 | 用同一套练习工具单听或静音声部、变速和查看和弦。免费版提供两轨或四轨，付费自定义分轨可分别选钢琴和吉他。适合接受联网分轨的用户。[手机与下载入口](https://moises.ai/products/moises-app/) · [桌面版](https://moises.ai/products/moises-desktop-app/) · [可选声部](https://help.moises.ai/hc/en-us/articles/19247459645724-How-do-I-separate-my-tracks-using-the-Custom-Upload-on-the-Mobile-App) |
| **Audacity + Intel OpenVINO** | Windows 桌面免费方案，模型在本机运行 | 采用 Demucs v4，可做“人声、伴奏”两轨，或“人声、鼓、贝斯、其他”四轨。插件允许选择设备，适合在现有 Intel 电脑上比较分轨听感。安装时要匹配插件声明支持的 Audacity 版本。[Intel 插件与安装入口](https://github.com/intel/openvino-plugins-ai-audacity) · [分轨模式](https://github.com/intel/openvino-plugins-ai-audacity/blob/main/doc/feature_doc/music_separation/README.md) · [Audacity 兼容说明](https://www.audacityteam.org/download/openvino/) |

如果希望使用上次测试的模型原版，作者也提供本地图形界面 **SubStemStudio**。该固定版本提供 Windows 源码运行和构建说明，未附预构建 Windows 安装包。桌面界面和命令行共用推理引擎，本机四轨 Base 的三分钟 CPU 耗时实测为 **63 分 51 秒**。[作者桌面程序](https://github.com/ArchiMickey/SubRoformer/blob/bf4e35aff7905c8cd43b8d7365ffd1bcc7d1df02/app/README.md) · [本机计时](subroformer-resources.md)

## 弦准的选择

若以低成本改善已有歌曲分析，优先让 MVSEP 输出六轨 WAV，交给弦准原有的逐音分析，同时在原混音上定位拍点和小节。若以缩短制谱时间为先，优先对照 Mureka 的 MIDI 草稿与分轨音频。MIDI 可用于定位候选音的起止时间，对滑音和揉弦仍可回听 WAV 并检查连续音高。手机端可以让练习者按歌曲选择本地分析或云端分轨。[弦准现有音频分析](../README.md#歌曲分析) · [Mureka 返回格式](https://platform.mureka.cn/docs/api/operations/post-v1-song-stem.html)

本次核对了公开接口、套餐与操作手册。云端产品在同一首三分钟歌曲上的实际等待时间、逐音准确率以及二胡独奏轨的分离能力仍缺本项目的同曲实测。上次使用的 20 段有独立的人声、贝斯、鼓与其他四轨参考。要核验钢琴与吉他的独立表现，适合另取具有这两种独立参考轨的流行音乐，分别检查串音和漏音。[既有对照的参考声部](separation-benchmark.md) · [多声部数据集 MoisesDB](https://music.ai/blog/press/introducing-moisesdb-the-ultimate-multitrack-dataset-for-source-separation-beyond-4-stems/)
