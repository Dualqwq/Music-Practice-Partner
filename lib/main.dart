import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'audio/device.dart';
import 'ui/style.dart';
import 'ui/tuner.dart';
import 'ui/song_page.dart';
import 'ui/score_page.dart';
import 'ui/settings_page.dart';
import 'ui/metronome.dart';
import 'settings.dart';
import 'updates.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      '琴搭子 · 音频模型与原生组件',
    ], await rootBundle.loadString('assets/notices.txt'));
  });
  await PracticeSettings.instance.load();
  final updates = ReleaseUpdater(await ReleaseVersion.installed());
  unawaited(updates.cleanInstalledPackages());
  runApp(Studio(updates: updates));
}

class Studio extends StatelessWidget {
  const Studio({super.key, this.updates});
  final ReleaseUpdater? updates;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '琴搭子 · Music-Practice-Partner',
    debugShowCheckedModeBanner: false,
    theme: appTheme(),
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Workbench(updates: updates),
  );
}

class Workbench extends StatefulWidget {
  const Workbench({super.key, this.updates});
  final ReleaseUpdater? updates;
  @override
  State<Workbench> createState() => _WorkbenchState();
}

class _WorkbenchState extends State<Workbench> with WidgetsBindingObserver {
  int page = 0;
  String? dismissedUpdate;
  Timer? updateTimer;
  static const names = ['实时调音', '歌曲分析', '乐谱练习', '节拍器', '设置'];
  static const icons = [
    Icons.tune_rounded,
    Icons.multitrack_audio_rounded,
    Icons.library_music_outlined,
    Icons.timer_outlined,
    Icons.settings_outlined,
  ];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PracticeSettings.instance.addListener(_preferencesChanged);
    if (widget.updates != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.updates!.setEnabled(PracticeSettings.instance.autoUpdate);
        }
      });
      updateTimer = Timer.periodic(const Duration(hours: 6), (_) {
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          widget.updates!.checkOnForeground();
        }
      });
    }
  }

  void _preferencesChanged() {
    widget.updates?.setEnabled(PracticeSettings.instance.autoUpdate);
    setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    PracticeSettings.instance.removeListener(_preferencesChanged);
    updateTimer?.cancel();
    widget.updates?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) widget.updates?.checkOnForeground();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      AudioDevice.instance.stop();
    }
  }

  void select(int value) {
    if (value == page) return;
    AudioDevice.instance.stop();
    setState(() => page = value);
  }

  void about() => showAboutDialog(
    context: context,
    applicationName: '琴搭子',
    applicationVersion: widget.updates?.installed.name,
    applicationIcon: const BrandMark(),
    children: const [
      SelectableText(
        '琴搭子（英文名 Music Practice Partner）是由 github 用户 Dualqwq 开发的音乐练习辅助工具，'
        '项目以 Apache 2.0 协议开源。问题反馈请联系 dualqwq@gmail.com',
      ),
    ],
  );
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= 870;
      final content = IndexedStack(
        index: page,
        children: [
          TunerPage(
            visible: page == 0,
            a4: PracticeSettings.instance.a4,
            octaves: PracticeSettings.instance.octaves,
          ),
          SongPage(
            a4: PracticeSettings.instance.a4,
            provider: PracticeSettings.instance.provider,
            cloudEnabled: PracticeSettings.instance.cloudEnabled,
          ),
          ScorePage(
            visible: page == 2,
            a4: PracticeSettings.instance.a4,
            provider: PracticeSettings.instance.provider,
            cloudEnabled: PracticeSettings.instance.cloudEnabled,
          ),
          const MetronomePage(),
          SettingsPage(updates: widget.updates),
        ],
      );
      return Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              if (wide)
                Container(
                  width: 185,
                  decoration: const BoxDecoration(
                    color: card,
                    border: Border(right: BorderSide(color: line)),
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 30, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(left: 4),
                        child: Brand(),
                      ),
                      const SizedBox(height: 48),
                      for (var i = 0; i < names.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Material(
                            color: i == page
                                ? const Color(0xFFE1EBE5)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                            child: ListTile(
                              dense: true,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              onTap: () => select(i),
                              leading: Icon(
                                icons[i],
                                size: 20,
                                color: i == page ? sea : muted,
                              ),
                              horizontalTitleGap: 11,
                              title: Text(
                                names[i],
                                style: TextStyle(
                                  color: i == page ? sea : muted,
                                  fontWeight: i == page
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ),
                      const Spacer(),
                      const Divider(),
                      TextButton.icon(
                        onPressed: about,
                        icon: const Icon(Icons.info_outline, size: 17),
                        label: const Text('关于琴搭子'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: Column(
                  children: [
                    if (!wide)
                      Container(
                        color: card,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 9,
                        ),
                        child: Row(
                          children: [
                            const Brand(compact: true),
                            const Spacer(),
                            IconButton(
                              tooltip: '关于琴搭子',
                              onPressed: about,
                              icon: const Icon(
                                Icons.info_outline,
                                size: 19,
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (widget.updates case final updates?)
                      ListenableBuilder(
                        listenable: updates,
                        builder: (context, _) {
                          final tag = updates.package?.tag;
                          if (page == 4 ||
                              updates.stage != UpdateStage.ready ||
                              tag == dismissedUpdate) {
                            return const SizedBox.shrink();
                          }
                          return Material(
                            color: pale,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              child: Row(
                                children: [
                                  Expanded(child: Text('琴搭子 $tag 已准备好安装')),
                                  TextButton(
                                    onPressed: updates.install,
                                    child: const Text('安装'),
                                  ),
                                  IconButton(
                                    tooltip: '稍后提醒',
                                    onPressed: () =>
                                        setState(() => dismissedUpdate = tag),
                                    icon: const Icon(Icons.close, size: 18),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    Expanded(child: content),
                  ],
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: page,
                onDestinationSelected: select,
                backgroundColor: card,
                indicatorColor: const Color(0xFFDFEAE0),
                height: 65,
                destinations: [
                  for (var i = 0; i < names.length; i++)
                    NavigationDestination(
                      icon: Icon(icons[i], size: 21),
                      label: names[i],
                    ),
                ],
              ),
      );
    },
  );
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key});
  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: accent,
      borderRadius: BorderRadius.circular(12),
    ),
    child: CustomPaint(painter: _Strings()),
  );
}

class _Strings extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final pen = Paint()
      ..color = const Color(0xFFFFF2D9)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(16, 8), const Offset(13, 28), pen);
    canvas.drawLine(const Offset(22, 9), const Offset(19, 29), pen);
    canvas.drawLine(const Offset(7, 25), const Offset(32, 16), pen);
    canvas.drawLine(const Offset(12, 30), const Offset(20, 33), pen);
    canvas.drawLine(const Offset(20, 33), const Offset(24, 27), pen);
  }

  @override
  bool shouldRepaint(_Strings old) => false;
}

class Brand extends StatelessWidget {
  const Brand({super.key, this.compact = false});
  final bool compact;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const BrandMark(),
      const SizedBox(width: 10),
      if (compact)
        const Text(
          '琴搭子',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 21,
            color: ink,
          ),
        )
      else
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '琴搭子',
              style: TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w800,
                color: ink,
                height: 1.18,
                letterSpacing: 1,
              ),
            ),
            Text(
              '二胡练习室',
              style: TextStyle(fontSize: 11, color: muted, letterSpacing: 1.4),
            ),
          ],
        ),
    ],
  );
}

class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final pad = box.maxWidth < 580 ? 16.0 : 30.0;
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          pad,
          box.maxWidth < 580 ? 20 : 26,
          pad,
          28,
        ),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      );
    },
  );
}
