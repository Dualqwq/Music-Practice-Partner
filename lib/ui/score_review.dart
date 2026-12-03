import 'package:flutter/material.dart';
import '../audio/music.dart';
import '../score/sheet.dart';
import 'jianpu_score.dart';
import 'source_detail.dart';
import 'style.dart';

Future<String?> editScoreReading(
  BuildContext context,
  String initial,
  int tonic, {
  String? title,
}) => showDialog<String>(
  context: context,
  builder: (_) => _EditReading(initial: initial, tonic: tonic, title: title),
);

/// Both views use the same source selection. Octave dots, beams and holds
/// are rendered by the same engraver used in the text editor.
class ScoreReviewPanel extends StatelessWidget {
  const ScoreReviewPanel({
    super.key,
    required this.sheet,
    required this.score,
    required this.selected,
    required this.pending,
    required this.pageNumber,
    required this.pageCount,
    required this.enabled,
    required this.onSelect,
    required this.onChange,
    required this.onConfirm,
    required this.onSkip,
    required this.onNextNote,
    required this.onClose,
    this.onOpenEditor,
    this.onPitchDrag,
    this.onAccidental,
  });
  final ScoreSheet sheet;
  final Score? score;
  final SourceNote selected;
  final int pageNumber, pageCount;
  final Set<int> pending;
  final bool enabled;
  final ValueChanged<int> onSelect;
  final ValueChanged<String> onChange;
  final VoidCallback onConfirm, onClose;
  final VoidCallback? onSkip, onNextNote;
  final VoidCallback? onOpenEditor;
  final void Function(int event, int steps)? onPitchDrag;
  final ValueChanged<int>? onAccidental;

  Future<void> _edit(BuildContext context, String initial) async {
    final result = await editScoreReading(context, initial, score?.tonic ?? 62);
    if (result != null && context.mounted) onChange(result);
  }

  @override
  Widget build(BuildContext context) {
    final source = sheet.text, events = score?.marks ?? const <ScoreMark>[];
    final active = events
        .where(
          (m) => !m.isHold && m.end > selected.start && m.start < selected.end,
        )
        .firstOrNull;
    final nearby =
        active ??
        events.where((m) => m.start >= selected.start).firstOrNull ??
        events.lastOrNull;
    final current = source.substring(selected.start, selected.end);
    final choice = selected.alternative;
    final hasChoice = choice != null && choice != current;
    final count = score?.notes.length;
    final rate = count == null || count == 0
        ? ''
        : '（${(100 * sheet.pending / count).toStringAsFixed(1)}%）';
    final contextMarks = nearby == null
        ? <ScoreMark>[]
        : events.where((m) => m.measure == nearby.measure).toList();
    final inkSelection = active == null
        ? const TextSelection.collapsed(offset: -1)
        : TextSelection(baseOffset: active.start, extentOffset: active.end);
    final paperView = _Pane(
      label: NotationScope.isStaff(context) ? '识别五线谱' : '识别简谱',
      child: score == null || contextMarks.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(15),
              child: Text('可在下方修改此处原文'),
            )
          : _MeasureStaff(
              score: Score(
                score!.notes,
                tonic: score!.tonic,
                marks: contextMarks,
                arcs: score!.arcs,
              ),
              source: source,
              selection: inkSelection,
              pending: pending,
              onSelect: enabled ? (m) => onSelect(m.event) : null,
              onPitchDrag: enabled ? onPitchDrag : null,
              onAccidental: enabled ? onAccidental : null,
            ),
    );
    final photoView = sheet.file == null
        ? null
        : _Pane(
            label: '原谱局部',
            child: SourceDetail(
              file: sheet.file!.path,
              aspect: sheet.draft.aspectRatio,
              box: selected.box,
            ),
          );
    return RepaintBoundary(
      key: const ValueKey('review-card'),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFFFFDF7),
          border: Border.all(color: line),
          borderRadius: BorderRadius.circular(14),
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '逐音校对',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 19,
                      color: ink,
                    ),
                  ),
                ),
                if (onNextNote != null)
                  IconButton(
                    tooltip: '下一个音符',
                    onPressed: enabled ? onNextNote : null,
                    icon: const Icon(Icons.skip_next_outlined, size: 18),
                    visualDensity: VisualDensity.compact,
                  ),
                IconButton(
                  tooltip: NotationScope.isStaff(context)
                      ? '返回整页五线谱'
                      : '返回整页简谱',
                  onPressed: enabled ? onClose : null,
                  icon: const Icon(Icons.close, size: 18),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            Wrap(
              spacing: 15,
              runSpacing: 4,
              children: [
                Text(
                  [
                    if (pageCount > 1) '第 $pageNumber 页',
                    if (nearby != null) '第 ${nearby.measure} 小节',
                    if (active != null)
                      '第 ${contextMarks.where((m) => !m.isHold && m.start <= active.start).length} 音',
                  ].join(' · '),
                  style: const TextStyle(
                    color: sea,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '本页待核 ${sheet.pending} / ${count ?? sheet.notes.length}$rate',
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
              ],
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (_, box) => photoView == null
                  ? paperView
                  : box.maxWidth >= 590
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 5, child: photoView),
                        const SizedBox(width: 12),
                        Expanded(flex: 6, child: paperView),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        photoView,
                        const SizedBox(height: 9),
                        paperView,
                      ],
                    ),
            ),
            if (selected.reason != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  hasChoice && selected.reason!.startsWith('本地读作')
                      ? '云端与本地的读法不同，请对照原谱选择。'
                      : selected.reason!,
                  style: const TextStyle(
                    color: ink,
                    fontSize: 14,
                    height: 1.45,
                  ),
                ),
              ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (_, box) {
                final w = hasChoice ? (box.maxWidth - 8) / 2 : box.maxWidth;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: w,
                      child: _ReadingCard(
                        label: '当前读法',
                        value: current,
                        tonic: score?.tonic ?? 62,
                        onTap: enabled ? () => _edit(context, current) : null,
                        icon: Icons.edit_outlined,
                        action: '修改当前音',
                      ),
                    ),
                    if (hasChoice)
                      SizedBox(
                        width: w,
                        child: _ReadingCard(
                          label: selected.reason == null ? '单次建议' : '备选读法',
                          value: choice,
                          tonic: score?.tonic ?? 62,
                          onTap: enabled ? () => onChange(choice) : null,
                          icon: Icons.swap_horiz,
                          action: '采用备选读法',
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (onOpenEditor != null)
                  OutlinedButton.icon(
                    onPressed: enabled ? onOpenEditor : null,
                    icon: const Icon(Icons.draw_outlined, size: 16),
                    label: const Text('在修改器中编辑'),
                  ),
                FilledButton.icon(
                  onPressed: enabled ? onConfirm : null,
                  icon: const Icon(Icons.check, size: 17),
                  label: const Text('确认并继续'),
                ),
                if (onSkip != null)
                  TextButton(
                    onPressed: enabled ? onSkip : null,
                    child: const Text('跳至下一处待核'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Pane extends StatelessWidget {
  const _Pane({required this.label, required this.child});
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: line),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(11, 7, 11, 6),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: muted,
            ),
          ),
        ),
        const Divider(height: 1),
        child,
      ],
    ),
  );
}

class _MeasureStaff extends StatelessWidget {
  const _MeasureStaff({
    required this.score,
    required this.source,
    required this.selection,
    this.pending = const {},
    this.onSelect,
    this.onPitchDrag,
    this.onAccidental,
    this.minHeight = 104,
    this.centerContents = false,
  });
  final Score score;
  final String source;
  final TextSelection selection;
  final Set<int> pending;
  final ValueChanged<ScoreMark>? onSelect;
  final void Function(int event, int steps)? onPitchDrag;
  final ValueChanged<int>? onAccidental;
  final double minHeight;
  final bool centerContents;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final lines = JianpuLayout.arrange(
        score,
        source,
        box.maxWidth,
        staffMode: NotationScope.isStaff(context),
      ).lines;
      return ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final line in lines)
              Builder(
                builder: (_) {
                  int? dragEvent;
                  var dragY = 0.0;
                  return GestureDetector(
                    excludeFromSemantics: true,
                    behavior: HitTestBehavior.opaque,
                    onTapUp: onSelect == null
                        ? null
                        : (d) {
                            final hit = line.notes
                                .where(
                                  (n) =>
                                      d.localPosition.dx >= n.bounds.left &&
                                      d.localPosition.dx < n.bounds.right,
                                )
                                .firstOrNull;
                            if (hit != null) {
                              final m = hit.glyph.mark;
                              if (onAccidental != null &&
                                  m.start == selection.start) {
                                onAccidental!(m.event);
                              } else {
                                onSelect!(m);
                              }
                            }
                          },
                    onVerticalDragStart: onPitchDrag == null
                        ? null
                        : (d) {
                            dragY = d.localPosition.dy;
                            dragEvent = line.notes
                                .where(
                                  (n) => n.bounds.contains(d.localPosition),
                                )
                                .firstOrNull
                                ?.glyph
                                .mark
                                .event;
                          },
                    onVerticalDragEnd: onPitchDrag == null
                        ? null
                        : (d) {
                            final steps = ((dragY - d.localPosition.dy) / 8)
                                .round();
                            if (dragEvent != null && steps != 0) {
                              onPitchDrag!(dragEvent!, steps);
                            }
                          },
                    child: CustomPaint(
                      size: Size(
                        centerContents
                            ? (line.notes.last.bounds.right + 10)
                                  .clamp(0, box.maxWidth)
                                  .toDouble()
                            : box.maxWidth,
                        line.height,
                      ),
                      painter: JianpuLinePainter(
                        line,
                        selection,
                        null,
                        onSelect,
                        pendingEvents: pending,
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      );
    },
  );
}

class _ReadingCard extends StatelessWidget {
  const _ReadingCard({
    required this.label,
    required this.value,
    required this.tonic,
    required this.onTap,
    required this.icon,
    required this.action,
  });
  final String label, value, action;
  final int tonic;
  final VoidCallback? onTap;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    Score? reading;
    try {
      reading = Score.parse(
        value,
        tonic: tonic,
        keepMarks: true,
        allowUnknown: true,
      );
    } on FormatException {
      reading = null;
    }
    return Semantics(
      button: true,
      label: action,
      child: Material(
        color: pale,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: const TextStyle(
                          fontSize: 12,
                          color: sea,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      icon == Icons.edit_outlined ? '修改' : '采用',
                      style: const TextStyle(fontSize: 12, color: sea),
                    ),
                    const SizedBox(width: 4),
                    Icon(icon, size: 15, color: sea),
                  ],
                ),
                if (reading != null)
                  _MeasureStaff(
                    score: reading,
                    source: value,
                    selection: const TextSelection.collapsed(offset: -1),
                    minHeight: 45,
                    centerContents: true,
                  )
                else
                  Text(
                    value.isEmpty ? '已移除' : value,
                    style: const TextStyle(color: ink),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditReading extends StatefulWidget {
  const _EditReading({required this.initial, required this.tonic, this.title});
  final String? title;
  final String initial;
  final int tonic;
  @override
  State<_EditReading> createState() => _EditReadingState();
}

class _EditReadingState extends State<_EditReading> {
  late final controller = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  String? error;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void save() {
    final text = controller.text.trim();
    if (text.isNotEmpty) {
      try {
        Score.parse(text, tonic: widget.tonic);
      } on FormatException catch (e) {
        setState(() => error = e.message);
        return;
      }
    }
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title ?? '修改此处乐谱'),
    content: TextField(
      key: const ValueKey('review-note-input'),
      controller: controller,
      autofocus: true,
      onSubmitted: (_) => save(),
      decoration: InputDecoration(
        labelText: '简谱或音名',
        helperText: '可补入多个音。清空可删除多识别的音。',
        helperMaxLines: 2,
        errorText: error,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: save, child: const Text('应用修改')),
    ],
  );
}
