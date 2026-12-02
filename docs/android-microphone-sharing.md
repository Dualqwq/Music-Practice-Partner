# 华为录音机与弦准能否同时收到麦克风声音

核查日期为 2026 年 11 月 26 日。目标设备为 HUAWEI Pura 70、HarmonyOS 4.2.0。练习时，希望华为自带录音机保存现场声音，同时让弦准根据同一只手机麦克风实时显示二胡音高。

**Pura 70 真机会在弦准开始监听时把华为录音机静音，停止监听后恢复收音。** 华为 4.2 使用指南支持分享已经保存的录音。查阅该机型的指南和公开开发接口，未找到让普通调音器在录音期间接收华为录音机实时声音的接口。[Pura 70 适用的华为录音机指南](https://consumer.huawei.com/cn/support/content/zh-cn15915326/) · [Android 录音输入共享规则](https://developer.android.com/media/platform/sharing-audio-input)

## Pura 70 真机录音

机型为 ADY-AL10，系统为 HarmonyOS 4.2.0，Android 兼容接口为 API 31。手机原有的华为录音机版本为 14.2.0.330，弦准为 1.5.0。两款原有应用完成了键盘标准音对照。先开始一条华为录音，再打开弦准，在同一条录音中依次保持监听关闭、开启监听、停止监听。三个阶段均用弦准自己的标准音键盘发音。手机原先设置的 A4 为 442 Hz，所以 D4 约为 295 Hz。

| 华为录音机持续录音时的操作 | 保存的同一份 61.01 秒 M4A 文件 | 系统对华为录音机的记录 |
| --- | --- | --- |
| 弦准在前台，尚未开启监听，弹 D4、A4 | 主频分别为 294.99 Hz、442.14 Hz | 收音正常 |
| 弦准开启监听，再弹 D4、A4 | 18.240–40.832 秒的左右声道同时为零，连续 22.592 秒 | 录音会话仍活动，已静音 |
| 弦准停止监听，再弹 A4、D4 | 主频分别为 442.04 Hz、295.00 Hz | 恢复收音 |

静音区间由保存后解码的 48 kHz 双声道音频逐帧得到。两个声道连续 1,084,416 帧都为零。录音时系统媒体库将该条新文件标记为 `is_pending=1`，这时 Android 只允许创建该文件的应用打开它。等录音完成后，华为录音机可以分享成品文件。弦准无法通过普通媒体读取权限，提前读取这条录音来测音高。[Android 媒体库对未完成文件的访问规则](https://developer.android.com/reference/android/provider/MediaStore.MediaColumns#IS_PENDING) · [华为录音机的文件分享方式](https://consumer.huawei.com/cn/support/content/zh-cn15915326/)

另一条 35.09 秒的华为录音同步核对了弦准表盘。在两个键发声约一秒时截取表盘，「实测基频」分别显示 **295.01 Hz** 和 **441.99 Hz**。华为文件的 **11.307–22.165 秒**左右声道连续 521,216 帧为零，覆盖这两次表盘读数。停止监听后，录音机又录到 442.02 Hz 和 295.06 Hz。此轮仅使用手机原有的两个应用。结束时核对了手机媒体音量为原值 0、键盘发音时长为原值 1.5 秒、无活动录音会话、无额外测试包。

## 华为的版本差异

| 设备或场景 | 华为公开说明支持的结论 |
| --- | --- |
| Pura 70，HarmonyOS 4.2 | 结束录音，长按或左滑录音文件即可分享，也可在「文件管理」中搜索 `Sounds`。华为列出的 4 系列文件目录为 `Sounds/Recordings`。第三方应用由此可以取得已保存的音频文件。[机型使用指南](https://consumer.huawei.com/cn/support/content/zh-cn15915326/) · [文件保存规则](https://consumer.huawei.com/cn/support/content/zh-cn16056525/) |
| HarmonyOS 4.2 的系统功能 | 华为记载，「多设备通信共享」短暂占用麦克风测距时，其他录音应用可能收到占用提示。华为也为部分中国大陆设备提供了系统录屏捕获应用语音通话的专用行为。两条说明均限定了场景，无法据此推断录音机与任意调音器的组合。[多设备通信共享](https://consumer.huawei.com/cn/support/content/zh-cn15881683/) · [华为系统录屏的机型、地区与通话条件](https://consumer.huawei.com/cn/support/content/zh-cn15996688/) |
| HarmonyOS 5.0 及以上 | 华为把录音机、录屏和非通话类音频列入非敏感场景。对于两款非敏感应用同时录音，官方建议先将系统更新至最新版，并说明部分应用仍会独占麦克风。开发者文档也说明当前系统只对部分录音流类型放宽限制。这些说明的适用范围不能延伸到 4.2.0。[华为 5.0 及以上版本支持说明](https://consumer.huawei.com/cn/support/content/zh-cn16056785/) · [华为录音并发策略](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/audio-recording-concurrency/) |

## 普通 Android 应用能取得哪一路声音

Android 10 起，框架可同时保持多个录音流开启，再按策略对各客户端静音。两个使用不同应用身份（UID）的普通录音应用竞争同一麦克风时，只有一方取得现场声音。没有敏感录音时，顶层可见界面优先，两者都没有顶层界面时，最近开始录音的一方优先。按开发指南，只有一方请求敏感录音时其优先，两方均请求敏感录音时，后开始的一方优先。分屏或麦克风前台服务会影响可见性或后台录音资格，不能自行使两个普通应用同时收到声音。[Android Developers 的优先规则](https://developer.android.com/media/platform/sharing-audio-input) · [AOSP 对多个活动流和静音的说明](https://source.android.com/docs/core/audio/concurrent) · [麦克风前台服务](https://developer.android.com/develop/background-work/services/fgs/service-types#microphone)

核对 Android 10 到 17 各大版本首个发布标签的 `AudioPolicyService::updateUidStates_l()`，普通物理输入的分配均要检查前台或最近录音的应用身份。Android 17 的默认分支还检查敏感输入、通话状态和录音操作权限。仅凭「系统预装」无法确定录音机在该判断中的资格。[Android 10](https://android.googlesource.com/platform/frameworks/av/+/refs/tags/android-10.0.0_r1/services/audiopolicy/service/AudioPolicyService.cpp#406) · [11](https://android.googlesource.com/platform/frameworks/av/+/refs/tags/android-11.0.0_r1/services/audiopolicy/service/AudioPolicyService.cpp#419) · [12](https://android.googlesource.com/platform/frameworks/av/+/refs/tags/android-12.0.0_r1/services/audiopolicy/service/AudioPolicyService.cpp#536) · [13](https://android.googlesource.com/platform/frameworks/av/+/refs/tags/android-13.0.0_r1/services/audiopolicy/service/AudioPolicyService.cpp#795) · [14](https://android.googlesource.com/platform/frameworks/av/+/refs/tags/android-14.0.0_r1/services/audiopolicy/service/AudioPolicyService.cpp#809) · [15](https://android.googlesource.com/platform/frameworks/av/+/refs/tags/android-15.0.0_r1/services/audiopolicy/service/AudioPolicyService.cpp#842) · [16](https://android.googlesource.com/platform/frameworks/av/+/refs/tags/android-16.0.0_r1/services/audiopolicy/service/AudioPolicyService.cpp#851) · [17](https://android.googlesource.com/platform/frameworks/av/+/refs/tags/android-17.0.0_r1/services/audiopolicy/service/AudioPolicyService.cpp#1113)

| 设置或身份 | 实际作用 |
| --- | --- |
| `MIC`、`UNPROCESSED`、`VOICE_RECOGNITION` | 选择麦克风的用途与相应预处理。`UNPROCESSED` 在设备支持时请求原始输入。普通应用选用语音识别输入，仍按普通应用的身份参与仲裁。[录音来源的定义](https://developer.android.com/reference/android/media/MediaRecorder.AudioSource) · [Android 17 录音策略](https://android.googlesource.com/platform/frameworks/av/+/refs/tags/android-17.0.0_r1/services/audiopolicy/service/AudioPolicyService.cpp#1130) |
| `setPrivacySensitive(false)`，Android 11 起 | 声明本路录音不要求隐私优先。`VOICE_COMMUNICATION`、`CAMCORDER` 默认敏感，其他常规来源默认不敏感。显式设置可改写本路默认值，另一应用仍须具备同时接收声音的资格。[AudioRecord.Builder](https://developer.android.com/reference/android/media/AudioRecord.Builder#setPrivacySensitive(boolean)) · [Android 录音共享场景](https://developer.android.com/media/platform/sharing-audio-input#sharing_scenarios) |
| AAudio 的 `SHARED` 和 `EXCLUSIVE` | 选择底层音频设备能否与其他流共享。`SHARED` 是默认值，系统仍会按应用身份决定每个录音流收到声音还是静音。[AAudio 的设备共享模式](https://developer.android.com/ndk/guides/audio/aaudio/aaudio) · [系统录音策略](https://source.android.com/docs/core/audio/concurrent) |
| 预装助理、无障碍服务 | 预装且持有系统助理角色的应用在后台、另一应用使用非敏感录音时，可以同时接收麦克风。文档还规定了无障碍服务界面在顶层、以 `VOICE_RECOGNITION` 采集时与另一应用并用的情形。系统检查真实服务身份，电话另有专用规则。[Android Developers 的角色条件](https://developer.android.com/media/platform/sharing-audio-input) · [Android 17 兼容性定义 §5.4.5](https://source.android.com/docs/compatibility/17/android-17-cdd#545_concurrent_capture) |
| Android 17 的系统录音特权 | 隐藏权限 `BYPASS_CONCURRENT_RECORD_AUDIO_RESTRICTION` 只授予平台签名或特许应用，受系统功能开关控制。源码还兼容 `CAPTURE_AUDIO_OUTPUT`。这些权限影响敏感录音或通话条件，普通录音的默认路径仍会核对当前选中的 UID。[系统权限声明](https://android.googlesource.com/platform/frameworks/base/+/refs/tags/android-17.0.0_r1/core/res/AndroidManifest.xml#7505) · [录音服务的权限校验](https://android.googlesource.com/platform/frameworks/av/+/refs/tags/android-17.0.0_r1/services/audiopolicy/service/AudioPolicyInterfaceImpl.cpp#880) · [实际判定](https://android.googlesource.com/platform/frameworks/av/+/refs/tags/android-17.0.0_r1/services/audiopolicy/service/AudioPolicyService.cpp#1113) |

## 录音机可以交付什么

- **已录好的文件。** Android 的 `RECORD_SOUND_ACTION` 可请求支持该操作的录音程序录一段声音，成功后返回文件的位置（URI）。华为录音机的手动分享同样以已保存文件为对象。即便已知最终保存目录，录制期间也未必可读，例如 Android 媒体库中的 `IS_PENDING` 标记启用时只允许写入方打开该文件。本机型录音机是否使用此标记尚无公开说明。[Android 录音操作约定](https://developer.android.com/reference/android/provider/MediaStore.Audio.Media#RECORD_SOUND_ACTION) · [媒体库待发布文件](https://developer.android.com/reference/android/provider/MediaStore.MediaColumns#IS_PENDING) · [华为录音机指南](https://consumer.huawei.com/cn/support/content/zh-cn15915326/)
- **双方约定的实时样本。** PCM 是解码或采集后的逐个声音采样值。如果掌控录音端，一次采集就可同时写文件、测音高，也可经受权限控制的应用间服务主动发送给指定调用方。普通第三方调音器没有公共接口可自行订阅任意录音机的私有采集缓冲。Android 的 `shareAudioHistory` 要求唤醒词捕获特权、录音方指定接收包并主动传递同步事件，仅适用于这类受控交接。[Android 应用间绑定服务](https://developer.android.com/develop/background-work/services/bound-services) · [Android 17 AudioRecord 历史缓冲交接](https://android.googlesource.com/platform/frameworks/base/+/refs/tags/android-17.0.0_r1/media/java/android/media/AudioRecord.java#1987)
- **系统播放的音频。** `MediaProjection` 配合 `AudioPlaybackCapture` 可以复制符合条件的应用播放流。华为录音机采集二胡声时，弦准只能通过这条接口取得录音机实际对外播放的声音。[Android 播放捕获](https://developer.android.com/media/platform/av-capture)

## 如何判断两边是否真的录到了

在 Android 10 及以上的调音器中，可在开始录音前注册 `AudioRecord.registerAudioRecordingCallback()`，并在有活动录音配置时通过 `isClientSilenced()` 检查框架是否正在将本客户端静音。双方计时正常只能证明录音流程持续运行。验证真机双录时，用另一台设备依次播放两个不同音高，并检查华为导出文件和调音器在**同一重叠时段**都记录到这两次音高变化。交换两个应用的启动顺序再做一遍。单靠房间安静、录音时长或麦克风指示点无法判定结果。[录音配置与静音通知](https://developer.android.com/media/platform/sharing-audio-input#configuration-changes) · [isClientSilenced](https://developer.android.com/reference/android/media/AudioRecordingConfiguration#isClientSilenced())

## 独立 Android 模拟器实测

测试使用已发布的弦准 1.7.2 和 Android 15（API 35，镜像 AE3A.240806.019）。镜像没有预装华为录音机。对照程序作为另一款普通 Android 应用运行，用系统麦克风接口、非敏感录音和麦克风前台服务，把接收的声音原样写成 48 kHz 单声道 WAV。合成标准音送入模拟器的虚拟麦克风。系统会话、弦准界面以及最终文件可分别检查。[模拟器的音频输入接口](https://developer.android.com/studio/run/emulator-console)

弦准 1.7.2 已使用音频库默认的共享采集模式。它在应用内切换页面时持续监听，整款应用进入 Android 后台时释放麦克风。因此测试让录音机先录，再把弦准切到前台开启监听。[弦准采集配置](../native/audio.cpp) · [共享模式的默认值](../native/vendor/miniaudio.h) · [调音页的生命周期](../lib/ui/tuner.dart)

在同一份录音中，弦准已经显示在前台但尚未开启监听时，录音机保留了 440 Hz 测试音，取样片段的频谱主峰为 439.42 Hz。开启监听后，两条录音会话都显示为活动状态，系统将录音机标记为静音。下表时间以 WAV 文件开头为零点。

| WAV 中的时间 | 弦准状态 | 测试录音机最终保存的采样 |
| --- | --- | --- |
| 9.38–11.46 秒 | 在前台，监听关闭 | 439.42 Hz，峰值 19000（16 位采样） |
| 16.14–27.06 秒 | 监听开启 | 524160 个采样全部为零 |
| 28.10–38.76 秒 | 监听开启 | 511680 个采样全部为零 |

另做了一次重叠时段对照。先让录音机持续写文件并开启弦准监听，然后向虚拟麦克风依次送入两个音。下表的读数和录音采样取自**同一次运行、同一时段**。系统记录也显示两条活动会话中只有录音机被静音。

| 输入 | 弦准实测基频 | 第二份 WAV 中的区间 | 该区间内的录音 |
| --- | --- | --- | --- |
| A4，440.00 Hz | 439.57 Hz | 7.56–11.72 秒 | 199680 个采样全部为零 |
| C5，523.25 Hz | 523.25 Hz | 13.02–15.62 秒 | 124800 个采样全部为零 |

测试录音机可以独立录下标准音。两款普通应用同时采集时，弦准能跟随音高变化，但录音机保存的同一时段为静音。虚拟输入在部分路由切换后中断，停止监听后的音频恢复情况没有作为结论依据。原始录音和区间测量记录保存在本地测试资料中。

