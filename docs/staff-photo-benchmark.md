# 弦准 1.9.1 五线谱逐页验收

## 四张实拍照片

基线使用 1.9.0 发布引擎。两张新图的参考谱由照片逐行抄录，先锁定参考，再用同一计分程序核对识读。旧图沿用上次的参考答案。以下均为自动输出。

| 原图 | 1.9.0 | 1.9.1 小节数 | 参考事件 | 差错 | 1.9.1 准确率 |
| --- | --- | ---: | ---: | ---: | ---: |
| [test3.jpg](../test3.jpg) | 97.35% | 41/41 | [189](../test/reference/test3-staff.txt) | 5 | **97.35%** |
| [test4.jpg](../test4.jpg) | 99.52% | 43/43 | [208](../test/reference/test4-staff.txt) | 1 | **99.52%** |
| [test5.jpg](../test5.jpg) | 82.59%（67/62 小节） | 62/62 | [316](../test/reference/test5-staff.txt) | 0 | **100.00%** |
| [test6.jpg](../test6.jpg) | 43/60 小节，页顶漏两行 | 60/60 | [350](../test/reference/test6-staff.txt) | 0 | **100.00%** |

test5 旧版在第 43 小节把跨三小节的休止误读成八小节，还把第 24 小节的倚音占作半拍。test6 旧版漏掉原谱第 63–79 小节，之后一行的谱号也读错。按固定小节序号打分，错位累积得到 483 次编辑、350 个参考事件，代入公式为 −38.00%。新版的第 24 与 78 小节，分别读出升 G 和升 D 倚音。

Android 15 x86_64 模拟器已实际安装并启动发布 APK 1.9.1。对 Flutter 解码出的原图像素，直接调用 APK 内的动态库和模型，test5 得到 62/62 小节、316 个事件，test6 得到 60/60 小节、350 个事件，两页均为零差错。Windows 的全套 14 页测试直接使用解包版内的引擎。

## 十张公开谱图

从 50 首传统小提琴曲中抽十首，每曲用发布者的第一张原版 PNG。先把固定字符串 `xianzhun-omr-20261127/` 与每首 MusicXML 的仓库路径拼接，按 SHA-256 的数值从小到大排序，取前十首。曲集版本、顺序和计分规则都在第一次公开图识读前固定。图像走应用的完整导入入口，评分程序另读作者提供的 MusicXML。[曲集固定版本](https://github.com/lorddev/fiddle-tunes/tree/2c2f188cb84198667dd7e8c37cf3229532ee4c77)

| 曲谱 | 小节数 | 参考事件 | 差错 | 准确率 | 原始材料 |
| --- | ---: | ---: | ---: | ---: | --- |
| Calliope House | 21 | 99 | 0 | 100.00% | [谱图](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/jigs/Calliope_House/Calliope_House-1.png) · [参考谱](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/jigs/Calliope_House/Calliope_House.musicxml) |
| An Rógaire Dubh | 19 | 100 | 0 | 100.00% | [谱图](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/jigs/An_Rogaire_Dubh/An_Rogaire_Dubh-1.png) · [参考谱](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/jigs/An_Rogaire_Dubh/An_Rogaire_Dubh.musicxml) |
| Master Crowley’s | 16 | 130 | 0 | 100.00% | [谱图](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/reels/Master_Crowleys/Master_Crowleys-1.png) · [参考谱](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/reels/Master_Crowleys/Master_Crowleys.musicxml) |
| O’Keeffe’s | 8 | 68 | 0 | 100.00% | [谱图](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/slides/OKeeffes/OKeeffes-1.png) · [参考谱](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/slides/OKeeffes/OKeeffes.musicxml) |
| The Kerfunten Jig | 18 | 86 | 0 | 100.00% | [谱图](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/jigs/The_Kerfunten_Jig/The_Kerfunten_Jig-1.png) · [参考谱](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/jigs/The_Kerfunten_Jig/The_Kerfunten_Jig.musicxml) |
| The Tenpenny Bit | 16 | 90 | 0 | 100.00% | [谱图](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/jigs/The_Tenpenny_Bit/The_Tenpenny_Bit-1.png) · [参考谱](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/jigs/The_Tenpenny_Bit/The_Tenpenny_Bit.musicxml) |
| Atholl Highlander | 32 | 167 | 0 | 100.00% | [谱图](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/jigs/Atholl_Highlander/Atholl_Highlander-1.png) · [参考谱](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/jigs/Atholl_Highlander/Atholl_Highlander.musicxml) |
| The Silver Spire | 18 | 142 | 0 | 100.00% | [谱图](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/reels/The_Silver_Spire/The_Silver_Spire-1.png) · [参考谱](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/reels/The_Silver_Spire/The_Silver_Spire.musicxml) |
| The Kid on the Mountain | 20 | 166 | 0 | 100.00% | [谱图](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/slip_jigs/The_Kid_on_the_Mountain/The_Kid_on_the_Mountain-1.png) · [参考谱](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/slip_jigs/The_Kid_on_the_Mountain/The_Kid_on_the_Mountain.musicxml) |
| The Star of Munster | 18 | 123 | 0 | 100.00% | [谱图](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/reels/The_Star_of_Munster/The_Star_of_Munster-1.png) · [参考谱](https://github.com/lorddev/fiddle-tunes/blob/2c2f188cb84198667dd7e8c37cf3229532ee4c77/reels/The_Star_of_Munster/The_Star_of_Munster.musicxml) |

十页共 1,171 个参考事件，0 次编辑，逐页最低 100.00%，合计 100.00%。这组外部样本覆盖本曲集的单谱表印刷体、不同拍号、反复段、和音和倚音。手写五线谱、多声部总谱和其他排版来源需要另行测量。

## 计分与复测

一个事件是同一小节内一次起拍，包括休止。起拍、时值以每四分音符 960 个单位比较。书写音高包含升降号和八度，双音逐音检查，前倚音的音高和顺序计入所附主音。反复段按纸面次序计一次，多小节休止按标数展开。力度、连弓、指法和版面美观另属其他指标。

逐小节计算两串事件之间最少的插入、删除和替换次数。每页准确率等于 1 减去编辑总数除以参考事件数，同时要求实际小节数和参考一致。阈值应用于每张原图，必须严格大于 95%。

在工程根目录，用 Python 3 下载固定图片并生成评分文件，再运行 Flutter 测试。Windows 的测试默认加载解包版的识读引擎。两步完成后，公开图每一处差错的小节、实际音符和参考音符保存在 `.work/public-staff/publicNN-result.json`。

```powershell
python tool/fetch_staff_benchmark.py
flutter test --no-pub --reporter expanded test/staff_photo_test.dart test/public_staff_photo_test.dart
```

应用的五线谱模型只接收谱行像素。参考谱、抽样清单和计分程序存放在测试目录及工程工具中。[实拍计分程序](../test/staff_photo_test.dart) · [公开图计分程序](../test/public_staff_photo_test.dart) · [抽样和取谱程序](../tool/fetch_staff_benchmark.py)
