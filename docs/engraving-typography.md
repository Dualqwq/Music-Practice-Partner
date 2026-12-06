# 琴搭子的谱面字体与连线排版

## 六张样谱的版式

《无畏》的简谱把直立、有衬线的数字作为视觉重心。第一、二页的数字宽度接近，八度点贴着数字，减时线贴着同一音组。短连线两端落在具体数字上方。第一页把中文题名居中，下面的英文副题另用斜体，声部和作者退到两侧。照片能确定这些版式特征，原排版所用字体的名称未知。[简谱第一页](../test1.jpg) · [简谱第二页](../test2.jpg)

第三、四张的五线谱叠有演奏者后写的简谱和弓法。看印刷层，三连音的“3”紧邻整组的符杠，有的位于符杠下方。第五、六张的印刷层更清晰，短连线两端贴近符头轮廓、随音高倾斜，符干朝上时也能看见下方的短弧。第五、六张包含多处成组短音，适合检查线条粗细、音组间白隙以及附点和符杠的相对位置。[第三张](../test3.jpg) · [第四张](../test4.jpg) · [第五张](../test5.jpg) · [第六张](../test6.jpg)

## 字体选择与分发

MuseScore 的 Leland 依照 SCORE 的传统印刷谱风格设计，发布的制谱参数指定配套西文字体 Edwin。Dorico Pro 同样支持 Leland 和 Steinberg 的 Bravura。LilyPond 的 Emmentaler 则提供另一套有印刷传统的字形。琴搭子采用 Leland 与 Edwin 作为主要谱面字体，已有 Bravura 补足其他音乐符号。SMuFL 是统一音乐符号码位和度量约定的规范。[Leland 项目](https://github.com/MuseScoreFonts/Leland) · [Leland 制谱参数](https://github.com/MuseScoreFonts/Leland/blob/d91cf5d21045e2c294541676ad386b7ffb4ac881/leland_metadata.json) · [Dorico 音乐字体](https://www.steinberg.help/r/dorico-pro/6.2/en/dorico/topics/library/library_music_fonts_c.html) · [LilyPond 字形示例](https://lilypond.org/doc/v2.24/Documentation/notation/replacing-the-notation-font) · [SMuFL](https://www.smufl.org/)

| 用途 | 随应用分发的字体 | 选用依据与上游来源 |
| --- | --- | --- |
| 谱号、符头、休止符、变音和三连音数字 | Leland 0.80 | 提供笔画有粗细变化的专用音乐字形及符干接点。三连音“3”的专用码位是 U+E883。[Leland 原件](https://github.com/MuseScoreFonts/Leland/tree/d91cf5d21045e2c294541676ad386b7ffb4ac881) |
| 简谱数字与西文 | Edwin 0.54 Roman、Italic | 直立数字 0–9 各占 0.556 个字身，有衬线，利于成组对齐。斜体供西文谱注使用。[Edwin 原件](https://github.com/MuseScoreFonts/Edwin/tree/14d82aca352c18d7cd31a40e7fa0d2e40b3f2805) |
| 中文曲名、速度文字、谱注 | 思源宋体 CN 2.003 Medium | 采用 Adobe 的简体中文地区字库，横细竖粗，适合居中标题与较小的注释。一个字重共映射 30,930 个 Unicode 码位，覆盖样谱之外的曲名。[Adobe 地区字库](https://github.com/adobe-fonts/source-han-serif/tree/7889f11bf31170b5d092a083b357c8c8130f89e0/SubsetOTF/CN) |

四个新增字体文件共 12,066,764 字节，约 11.51 MiB。它们逐字节保留上游原件，随应用分发各自的 SIL Open Font License 1.1 许可。简谱的八度点、减时线、跨音符连线的位置由排版器根据音符计算。[Leland 许可](../assets/engraving/Leland-OFL.txt) · [Edwin 许可](../assets/engraving/Edwin-OFL.txt) · [思源宋体许可](../assets/engraving/SourceHanSerif-OFL.txt)

## 连线和三连音的摆放依据

- **端点与弧度**　先确定两个端点附近的符头、八度点或其他标记的实际边缘，再按跨度和中间符号所需的净空调节弧度。Dorico 在五线谱上让线上的符头与上方连线端点间隔四分之一线间，间内符头的默认距离为半个线间。符干方向不同时，端点贴近符头有助于显示音高走向。一个线间就是相邻两条谱线的距离。[Dorico 端点位置](https://www.steinberg.help/r/dorico-pro/6.2/en/dorico/topics/notation_reference/notation_reference_slurs/notation_reference_slurs_position_endpoint_c.html)
- **线粗**　同一比例下，Leland 给出的谱线粗为 0.11 线间，符干 0.10，符杠 0.50。圆滑线与延音线在端点为 0.05、中部为 0.21 线间，短线也能保留细尖端与清楚的腰部。[Leland 制谱参数](https://github.com/MuseScoreFonts/Leland/blob/d91cf5d21045e2c294541676ad386b7ffb4ac881/leland_metadata.json)
- **三连音**　“3”以所属音组为单位居中。成组符杠已明确起止时，MuseScore 的自动设置通常省去括号。需要括号时，为数字在括号中央留空。数字和弧线同时存在时，分别检查符杠一侧及符头一侧的空间。[MuseScore 三连音与括号](https://handbook.musescore.org/notation/rhythm-meter-and-measures/tuplets)
- **识别约束**　琴搭子核对整行与局部复读的起止标记。若两条候选连线首尾落在同一个音上，识别器结合原图中的弧形墨迹重新定位，合并声部后再校验端点。同音延音线延长相邻同音的时值，连弓线标示乐句中的连奏。跨行的连线继续沿同一侧绘制。[MuseScore 连线与延音线](https://handbook.musescore.org/notation/expressive-markings/slurs-and-ties)
