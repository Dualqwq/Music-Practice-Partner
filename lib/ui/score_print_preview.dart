import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../audio/device.dart';
import '../audio/music.dart';
import '../score/print_source.dart';
import '../score/print_writer.dart';
import 'score_print_layout.dart';
import 'style.dart';

enum _Scope { all, current, range }

class ScorePrintPreview extends StatefulWidget {
  const ScorePrintPreview({
    super.key,
    required this.source,
    required this.currentPage,
    required this.notation,
    this.saveFile,
  });
  final PrintSource source;
  final int currentPage;
  final ScoreDisplay notation;
  final Future<String?> Function(File file, String name, String extension)?
  saveFile;
  @override
  State<ScorePrintPreview> createState() => _ScorePrintPreviewState();
}

class _ScorePrintPreviewState extends State<ScorePrintPreview> {
  late ScoreDisplay notation = widget.notation;
  PrintFormat format = PrintFormat.pdf;
  PrintLayout layout = PrintLayout.paged;
  PrintPaper paper = PrintPaper.a4;
  _Scope scope = _Scope.all;
  bool landscape = false,
      saving = false,
      cancelled = false,
      choosingFile = false;
  int pixels = 1600, page = 0;
  double zoom = 1, progress = 0;
  late final pagesInput = TextEditingController(
    text: '${widget.currentPage + 1}',
  );
  final scroll = ScrollController();
  ScorePrintPlan? plan;
  String? error, saved;

  @override
  void initState() {
    super.initState();
    arrange();
  }

  @override
  void dispose() {
    cancelled = true;
    scroll.dispose();
    pagesInput.dispose();
    super.dispose();
  }

  void arrange() {
    try {
      final count = widget.source.pages.length;
      final selected = switch (scope) {
        _Scope.all => List.generate(count, (i) => i),
        _Scope.current => [widget.currentPage],
        _Scope.range => parsePrintPages(pagesInput.text, count),
      };
      plan = ScorePrintPlan.arrange(
        widget.source,
        selected,
        ScorePrintOptions(
          notation: notation,
          format: format,
          layout: layout,
          paper: paper,
          landscape: landscape,
          imageWidth: pixels,
        ),
      );
      error = null;
    } on FormatException catch (e) {
      plan = null;
      error = e.message;
    }
    page = 0;
    saved = null;
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void change(VoidCallback f) {
    setState(() {
      f();
      arrange();
    });
  }

  String get notationName => notation == ScoreDisplay.staff ? '五线谱' : '简谱';
  String get layoutName => layout == PrintLayout.paged ? '分页' : '连续长页';
  Future<void> save() async {
    final chosen = plan;
    if (saving || chosen == null) return;
    setState(() {
      saving = true;
      cancelled = false;
      progress = 0;
      saved = null;
    });
    Directory? dir;
    try {
      dir = await Directory.systemTemp.createTemp('xianyin-print-');
      final file = await writeScorePrint(
        chosen,
        dir,
        cancelled: () => cancelled,
        onProgress: (n) {
          if (mounted) setState(() => progress = n);
        },
      );
      if (!mounted || cancelled) return;
      setState(() => choosingFile = true);
      final clean = widget.source.title.replaceAll(
        RegExp(r'[<>:"/\\|?*\x00-\x1f]'),
        '_',
      );
      final stem = String.fromCharCodes(clean.runes.take(65));
      final ext = chosen.options.extension;
      final name = '$stem-$notationName-$layoutName.$ext';
      final path = await (widget.saveFile ?? AudioDevice.instance.savePrint)(
        file,
        name,
        ext,
      );
      if (path != null && mounted) setState(() => saved = '已保存 · $path');
    } on PrintCancelled {
      /* The temporary directory is removed below. */
    } catch (e) {
      if (mounted) setState(() => saved = '导出失败 · $e');
    } finally {
      try {
        await dir?.delete(recursive: true);
      } finally {
        if (mounted) {
          setState(() {
            saving = false;
            choosingFile = false;
          });
        }
      }
    }
  }

  Widget settings(void Function(VoidCallback) update) {
    Widget choices<T>(
      String label,
      Map<T, String> values,
      T current,
      void Function(T) select,
    ) => Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w700, color: ink),
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 6,
            runSpacing: 2,
            children: [
              for (final e in values.entries)
                ChoiceChip(
                  label: Text(e.value),
                  selected: e.key == current,
                  onSelected: saving
                      ? null
                      : (_) => update(() => select(e.key)),
                ),
            ],
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        choices(
          '原谱范围',
          {
            _Scope.all: '整谱',
            _Scope.current: '当前页（${widget.currentPage + 1}）',
            if (widget.source.pages.length > 1) _Scope.range: '指定页',
          },
          scope,
          (v) => scope = v,
        ),
        if (scope == _Scope.range)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              controller: pagesInput,
              onChanged: (_) => update(() {}),
              decoration: InputDecoration(
                labelText: '原谱页码（共 ${widget.source.pages.length} 页）',
                hintText: '1, 3-5',
                errorText: error,
                errorMaxLines: 2,
              ),
              enabled: !saving,
            ),
          ),
        choices(
          '记谱方式',
          {ScoreDisplay.numbered: '简谱', ScoreDisplay.staff: '五线谱'},
          notation,
          (v) => notation = v,
        ),
        choices(
          '文件格式',
          {PrintFormat.pdf: 'PDF', PrintFormat.png: 'PNG 图片'},
          format,
          (v) => format = v,
        ),
        choices(
          '排版',
          {
            PrintLayout.paged: format == PrintFormat.png ? '分页图集' : '分页',
            PrintLayout.continuous: format == PrintFormat.png ? '一张长图' : '连续长页',
          },
          layout,
          (v) => layout = v,
        ),
        if (format == PrintFormat.png)
          choices(
            '图片宽度',
            {720: '720 px', 1080: '1080 px', 1600: '1600 px', 2400: '2400 px'},
            pixels,
            (v) => pixels = v,
          ),
        if (format == PrintFormat.pdf || layout == PrintLayout.paged) ...[
          choices(
            format == PrintFormat.png ? '页面比例' : '纸张',
            {for (final p in PrintPaper.values) p: p.label},
            paper,
            (v) => paper = v,
          ),
          choices(
            '纸张方向',
            {false: '纵向', true: '横向'},
            landscape,
            (v) => landscape = v,
          ),
        ],
        if (format == PrintFormat.png && layout == PrintLayout.paged)
          const Text('分页图片按顺序存入一个 ZIP 文件。', style: TextStyle(color: muted)),
      ],
    );
  }

  Future<void> mobileSettings() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) => FractionallySizedBox(
        heightFactor: .85,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  settings((f) {
                    change(f);
                    refresh(() {});
                  }),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: FilledButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.preview_outlined),
                  label: const Text('查看预览'),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  void turn(int index) {
    setState(() => page = index);
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Widget proof(ScorePrintPlan p) {
    final sheet = p.pages[page];
    return Column(
      children: [
        Material(
          color: card,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: '上一页',
                onPressed: page == 0 ? null : () => turn(page - 1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${page + 1} / ${p.pages.length}'),
              IconButton(
                tooltip: '下一页',
                onPressed: page + 1 == p.pages.length
                    ? null
                    : () => turn(page + 1),
                icon: const Icon(Icons.chevron_right),
              ),
              const SizedBox(width: 12),
              IconButton(
                tooltip: '缩小预览',
                onPressed: zoom <= 1 ? null : () => setState(() => zoom -= .5),
                icon: const Icon(Icons.zoom_out),
              ),
              Text('${(zoom * 100).round()}%'),
              IconButton(
                tooltip: '放大预览',
                onPressed: zoom >= 3 ? null : () => setState(() => zoom += .5),
                icon: const Icon(Icons.zoom_in),
              ),
            ],
          ),
        ),
        Expanded(
          child: ColoredBox(
            color: const Color(0xffdfe3df),
            child: LayoutBuilder(
              builder: (context, box) {
                final width =
                    math.min(930.0, math.max(120.0, box.maxWidth - 24)) * zoom;
                final scale = width / sheet.size.width,
                    height = sheet.size.height * scale;
                final slices = (height / 500).ceil();
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: math.max(box.maxWidth, width + 24),
                    height: box.maxHeight,
                    child: Scrollbar(
                      controller: scroll,
                      child: ListView.builder(
                        controller: scroll,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        itemCount: slices,
                        itemBuilder: (context, i) {
                          final top = i * 500.0,
                              part = math.min(500.0, height - top);
                          return Center(
                            child: ClipRect(
                              child: CustomPaint(
                                size: Size(width, part),
                                painter: _PrintSlice(p, sheet, top, scale),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 840;
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('乐谱导出预览'),
          actions: [
            if (!wide)
              TextButton.icon(
                onPressed: saving ? null : mobileSettings,
                icon: const Icon(Icons.tune),
                label: const Text('排版设置'),
              ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    if (wide)
                      SizedBox(
                        width: 300,
                        child: ListView(
                          padding: const EdgeInsets.all(18),
                          children: [settings(change)],
                        ),
                      ),
                    Expanded(
                      child: plan == null
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Text(error ?? '请选原谱页'),
                              ),
                            )
                          : proof(plan!),
                    ),
                  ],
                ),
              ),
              if (saving)
                LinearProgressIndicator(value: choosingFile ? null : progress),
              if (saved != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  child: SelectableText(saved!, maxLines: 3),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        saving
                            ? (choosingFile
                                  ? '选择保存位置…'
                                  : '正在生成 ${(100 * progress).round()}%')
                            : '$notationName · $layoutName · ${plan?.options.extension.toUpperCase() ?? format.name.toUpperCase()}',
                      ),
                    ),
                    if (saving && !choosingFile)
                      TextButton(
                        onPressed: () => setState(() => cancelled = true),
                        child: const Text('取消'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: saving || plan == null ? null : save,
                        icon: const Icon(Icons.save_alt),
                        label: const Text('保存到文件'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrintSlice extends CustomPainter {
  const _PrintSlice(this.plan, this.page, this.top, this.scale);
  final ScorePrintPlan plan;
  final ScorePrintPage page;
  final double top, scale;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(0, -top);
    canvas.scale(scale);
    final clip = Rect.fromLTWH(
      0,
      top / scale,
      page.size.width,
      size.height / scale,
    );
    canvas.clipRect(clip);
    plan.paint(canvas, page, clip);
  }

  @override
  bool shouldRepaint(_PrintSlice old) =>
      old.plan != plan ||
      old.page != page ||
      old.top != top ||
      old.scale != scale;
}
