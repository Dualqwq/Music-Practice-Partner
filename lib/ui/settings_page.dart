import 'package:flutter/material.dart';
import '../main.dart' show PageBody;
import '../settings.dart';
import '../updates.dart';
import '../cloud/service.dart';
import 'style.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.settings, this.updates});
  final PracticeSettings? settings;
  final ReleaseUpdater? updates;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final prefs = widget.settings ?? PracticeSettings.instance;
  late final frequency = TextEditingController(
    text: prefs.a4.toStringAsFixed(1),
  );
  final secret = TextEditingController();
  String? status, keyNotice;
  bool keyBusy = false;
  void refresh() => setState(() {});
  @override
  void initState() {
    super.initState();
    prefs.addListener(refresh);
  }

  @override
  void dispose() {
    prefs.removeListener(refresh);
    frequency.dispose();
    secret.dispose();
    super.dispose();
  }

  Future<void> apply() async {
    try {
      await prefs.change(
        reference: double.tryParse(frequency.text.trim()) ?? double.nan,
      );
      if (mounted) setState(() => status = '已保存标准音频率');
    } catch (e) {
      if (mounted) tell(context, e);
    }
  }

  Future<void> keyAction(
    Future<void> Function() action, {
    String? notice,
    bool clear = false,
  }) async {
    if (keyBusy) return;
    setState(() {
      keyBusy = true;
      keyNotice = null;
    });
    try {
      await action();
      if (!mounted) return;
      if (clear) {
        secret.clear();
        FocusManager.instance.primaryFocus?.unfocus();
      }
      setState(() => keyNotice = notice);
    } catch (e) {
      if (mounted) tell(context, e);
    } finally {
      if (mounted) setState(() => keyBusy = false);
    }
  }

  Future<void> saveSecret(bool persist) {
    final provider = prefs.provider, text = secret.text;
    return keyAction(
      () async {
        if (persist) {
          await prefs.saveKey(provider, text);
        } else {
          prefs.useSessionKey(provider, text);
        }
      },
      clear: true,
      notice: persist ? '已加密保存 ${provider.label} 密钥' : '本次运行使用刚输入的密钥',
    );
  }

  Widget cloudSettings() {
    final p = prefs.provider, envOnly = prefs.environmentOnly(p);
    final source = switch (prefs.sourceFor(p)) {
      ApiKeySource.none => '尚未配置可用密钥',
      ApiKeySource.encrypted => '当前使用系统加密保存的密钥',
      ApiKeySource.environment => '当前使用环境变量 ${p.keyVariable}',
      ApiKeySource.session => '当前使用本次临时输入的密钥',
    };
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: heading('云端模型复核', icon: Icons.cloud_outlined),
            subtitle: Text(
              prefs.cloudEnabled
                  ? '导入后先在本机分析。点按谱页或歌曲的复核按钮才会联网。'
                  : '当前只在本机识谱和分析歌曲。',
            ),
            value: prefs.cloudEnabled,
            onChanged: (v) async {
              try {
                await prefs.change(cloudReview: v);
              } catch (e) {
                if (mounted) tell(context, e);
              }
            },
          ),
          const Divider(height: 24),
          const Text('复核服务', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final service in const [
                CloudProvider.deepseek,
                CloudProvider.gemini,
              ])
                ChoiceChip(
                  label: Text(service.label),
                  selected: p == service,
                  onSelected: keyBusy
                      ? null
                      : (_) {
                          if (p == service) return;
                          secret.clear();
                          keyAction(() => prefs.change(cloudProvider: service));
                        },
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  source,
                  style: const TextStyle(
                    color: sea,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: '重新读取密钥来源',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: keyBusy
                    ? null
                    : () => keyAction(prefs.refreshKeys, notice: '已重新读取密钥来源'),
              ),
            ],
          ),
          if (prefs.unreadable(p) && !envOnly)
            const Text(
              '已保存的密钥暂时无法解密。可以重新保存或移除该条目。',
              style: TextStyle(color: accent),
            ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('仅使用环境变量'),
            value: envOnly,
            onChanged: keyBusy
                ? null
                : (value) {
                    secret.clear();
                    keyAction(() => prefs.useEnvironmentOnly(p, value == true));
                  },
          ),
          if (!envOnly) ...[
            const SizedBox(height: 8),
            TextField(
              key: ValueKey('credential-${p.name}'),
              controller: secret,
              enabled: !keyBusy,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              autofillHints: const [],
              onChanged: (_) => setState(() => keyNotice = null),
              decoration: InputDecoration(
                labelText: '${p.label} API 密钥',
                hintText: '输入或粘贴新密钥',
                prefixIcon: const Icon(Icons.key_outlined),
              ),
              onSubmitted: (value) {
                if (value.trim().isNotEmpty) saveSecret(true);
              },
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.icon(
                  onPressed: keyBusy || secret.text.trim().isEmpty
                      ? null
                      : () => saveSecret(true),
                  icon: const Icon(Icons.lock_outline, size: 17),
                  label: const Text('加密保存'),
                ),
                OutlinedButton(
                  onPressed: keyBusy || secret.text.trim().isEmpty
                      ? null
                      : () => saveSecret(false),
                  child: const Text('仅本次使用'),
                ),
                if (prefs.hasSaved(p))
                  TextButton(
                    onPressed: keyBusy
                        ? null
                        : () => keyAction(
                            () => prefs.deleteKey(p),
                            clear: true,
                            notice: '已移除本设备保存的密钥',
                          ),
                    child: const Text('移除已保存密钥'),
                  ),
                if (prefs.hasSession(p))
                  TextButton(
                    onPressed: keyBusy
                        ? null
                        : () => keyAction(() async {
                            prefs.useSessionKey(p, '');
                          }, clear: true),
                    child: const Text('清除临时密钥'),
                  ),
              ],
            ),
          ],
          if (keyNotice != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(keyNotice!, style: const TextStyle(color: sea)),
            ),
          const SizedBox(height: 8),
          Text(
            envOnly
                ? '从 ${p.keyVariable} 读取此服务密钥。'
                : '已保存的密钥下次打开仍可用。未输入或保存时，自动读取 ${p.keyVariable}。',
            style: const TextStyle(color: muted, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Text(
            p == CloudProvider.deepseek
                ? '复核时会将所选谱图裁片，或歌曲片段的频谱、音符和拍点发给 DeepSeek。歌曲音频留在设备上。'
                : '复核时会将所选谱图裁片，或歌曲片段的音频和候选音符发给 Gemini。',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PageBody(
    children: [
      pageTitle('设置', '管理应用更新、云端复核、标准音和键盘范围。'),
      const SizedBox(height: 20),
      if (widget.updates case final updates?) ...[
        ListenableBuilder(
          listenable: updates,
          builder: (context, _) => panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading('应用更新', icon: Icons.system_update_alt),
                const SizedBox(height: 6),
                Text(
                  'Music-Practice-Partner · 当前版本 ${updates.installed.name}',
                  style: const TextStyle(color: muted),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('自动更新'),
                  subtitle: const Text('自动从 GitHub 检查并下载正式版，安装前会提示确认。'),
                  value: prefs.autoUpdate,
                  onChanged: (enabled) async {
                    try {
                      await prefs.change(automaticUpdates: enabled);
                    } catch (e) {
                      if (context.mounted) tell(context, e);
                    }
                  },
                ),
                if (updates.stage == UpdateStage.downloading) ...[
                  LinearProgressIndicator(value: updates.progress),
                  const SizedBox(height: 6),
                ],
                Text(
                  updates.stage == UpdateStage.downloading
                      ? '${updates.message} · ${(updates.progress * 100).round()}%'
                      : updates.message,
                  style: const TextStyle(color: muted),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    if (updates.stage == UpdateStage.ready)
                      FilledButton.icon(
                        onPressed: updates.install,
                        icon: const Icon(Icons.install_mobile),
                        label: const Text('安装更新'),
                      ),
                    OutlinedButton.icon(
                      onPressed: updates.busy ? null : () => updates.check(),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('检查更新'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
      ],
      cloudSettings(),
      const SizedBox(height: 14),
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            heading('标准音与键盘', icon: Icons.piano_outlined),
            const SizedBox(height: 15),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 175,
                  child: TextField(
                    controller: frequency,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'A4 标准音',
                      suffixText: 'Hz',
                    ),
                    onSubmitted: (_) => apply(),
                  ),
                ),
                OutlinedButton(onPressed: apply, child: const Text('应用频率')),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              status ?? '范围 400–480 Hz，可精确到 0.1 Hz。调音、琴键和练习谱播放共用此值。',
              style: const TextStyle(color: muted),
            ),
            const Divider(height: 32),
            const Text('键盘同时显示的八度数'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (var n = 1; n <= 4; n++)
                  ChoiceChip(
                    label: Text('$n 个八度'),
                    selected: prefs.octaves == n,
                    onSelected: (_) async {
                      try {
                        await prefs.change(span: n);
                      } catch (e) {
                        if (context.mounted) tell(context, e);
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              '向左滑动琴键看高音，向右滑动看低音。音域 C1–B7。',
              style: TextStyle(color: muted),
            ),
          ],
        ),
      ),
    ],
  );
}
