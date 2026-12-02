import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../audio/music.dart';
import '../score/reader.dart';
import 'style.dart';
import 'jianpu_score.dart';

String formatBeats(double beats) => double.parse(
  beats.toStringAsFixed(3),
).toString().replaceFirst(RegExp(r'\.0$'), '');

/// Both handles and the moving window snap to the selected unit.
class ScoreRangePicker extends StatefulWidget {
  const ScoreRangePicker({
    super.key,
    required this.score,
    required this.range,
    required this.onChanged,
    this.measureRange,
  });
  final Score score;
  final NoteRange range;
  final ValueChanged<NoteRange>? onChanged;
  final NoteRange? measureRange;
  @override
  State<ScoreRangePicker> createState() => _ScoreRangePickerState();
}

enum _Drag { start, end, move, create }

class _ScoreRangePickerState extends State<ScoreRangePicker> {
  static const inset = 18.0, height = 74.0;
  late NoteRange original;
  double anchor = 0;
  _Drag mode = _Drag.move;
  bool get byMeasure => widget.measureRange != null;
  NoteRange get units => widget.measureRange ?? widget.range;
  int get count =>
      byMeasure ? widget.score.measures.length : widget.score.notes.length;
  NoteRange get full => (start: 0, end: count);

  double _position(double x, double width) =>
      ((x - inset) * count / (width - 2 * inset)).clamp(0.0, count.toDouble());
  int _note(double position) => position.floor().clamp(0, count - 1);

  void _begin(DragStartDetails event, double width) {
    original = units;
    final point = event.localPosition;
    anchor = _position(point.dx, width);
    final step = (width - 2 * inset) / count;
    final nearStart = (point.dx - (inset + original.start * step)).abs() <= 20;
    final nearEnd = (point.dx - (inset + original.end * step)).abs() <= 20;
    if (nearStart && nearEnd) {
      mode = point.dy < height / 3
          ? _Drag.start
          : point.dy > height * 2 / 3
          ? _Drag.end
          : _Drag.move;
    } else if (nearStart) {
      mode = _Drag.start;
    } else if (nearEnd) {
      mode = _Drag.end;
    } else if (original == full ||
        anchor < original.start ||
        anchor >= original.end) {
      mode = _Drag.create;
    } else {
      mode = _Drag.move;
    }
  }

  void _drag(DragUpdateDetails event, double width) {
    final position = _position(event.localPosition.dx, width);
    final delta = (position - anchor).round();
    final shift = delta.clamp(-original.start, count - original.end);
    final range = switch (mode) {
      _Drag.start => (
        start: (original.start + delta).clamp(0, original.end - 1),
        end: original.end,
      ),
      _Drag.end => (
        start: original.start,
        end: (original.end + delta).clamp(original.start + 1, count),
      ),
      _Drag.move => (start: original.start + shift, end: original.end + shift),
      _Drag.create => (
        start: math.min(_note(anchor), _note(position)),
        end: math.max(_note(anchor), _note(position)) + 1,
      ),
    };
    if (range != units) widget.onChanged?.call(range);
  }

  Future<void> _choose(bool start) async {
    final current = start ? units.start : units.end - 1;
    final answer = await showDialog<int>(
      context: context,
      builder: (_) => _NoteDialog(
        title: start ? '选择起点' : '选择终点',
        score: widget.score,
        byMeasure: byMeasure,
        current: current,
        first: start ? 0 : units.start,
        last: start ? units.end - 1 : count - 1,
      ),
    );
    if (answer == null || !mounted) return;
    widget.onChanged?.call(
      start
          ? (start: answer, end: units.end)
          : (start: units.start, end: answer + 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    final range = units, enabled = widget.onChanged != null;
    Widget endpoint(bool isStart) {
      final index = isStart ? range.start : range.end - 1;
      final event = byMeasure
          ? (isStart
                ? widget.score.measures[index].first
                : widget.score.measures[index].end - 1)
          : index;
      return OutlinedButton(
        onPressed: enabled ? () => _choose(isStart) : null,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          minimumSize: const Size(0, 40),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${isStart ? '起点' : '终点'}  ${byMeasure ? '第 ' : ''}${index + 1}${byMeasure ? ' 小节' : ''}',
            ),
            const SizedBox(width: 6),
            JianpuNoteSymbol(
              widget.score.notes[event],
              key: ValueKey(isStart ? 'start-note-symbol' : 'end-note-symbol'),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          byMeasure ? '拖动两端或点选小节，选区按整小节对齐。' : '拖两端调整范围，拖窗口中间平移。点按音符可单选。',
          style: const TextStyle(color: muted, fontSize: 13),
        ),
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth;
            return Semantics(
              label: '乐谱选段窗口',
              value:
                  '第 ${range.start + 1} 至 ${range.end} 个，共 $count ${byMeasure ? '小节' : '个音符或休止'}',
              child: GestureDetector(
                key: const ValueKey('score-range-strip'),
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onHorizontalDragStart: enabled ? (e) => _begin(e, width) : null,
                onHorizontalDragUpdate: enabled ? (e) => _drag(e, width) : null,
                onTapUp: enabled
                    ? (e) {
                        final note = _note(
                          _position(e.localPosition.dx, width),
                        );
                        widget.onChanged!((start: note, end: note + 1));
                      }
                    : null,
                child: MouseRegion(
                  cursor: enabled ? SystemMouseCursors.grab : MouseCursor.defer,
                  child: SizedBox(
                    width: double.infinity,
                    height: height,
                    child: CustomPaint(
                      painter: _Strip(
                        widget.score,
                        range,
                        inset,
                        byMeasure,
                        NotationScope.isStaff(context),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            endpoint(true),
            endpoint(false),
            TextButton(
              onPressed: enabled && range != full
                  ? () => widget.onChanged!(full)
                  : null,
              child: const Text('选全谱'),
            ),
          ],
        ),
      ],
    );
  }
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog({
    required this.title,
    required this.score,
    required this.byMeasure,
    required this.current,
    required this.first,
    required this.last,
  });
  final String title;
  final Score score;
  final bool byMeasure;
  final int current, first, last;
  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final scroll = ScrollController(
    initialScrollOffset: math.max(0, widget.current - widget.first - 2) * 48.0,
  );
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
    content: SizedBox(
      width: 340,
      height: math.min(340.0, (widget.last - widget.first + 1) * 48.0),
      child: ListView.builder(
        controller: scroll,
        itemExtent: 48,
        itemCount: widget.last - widget.first + 1,
        itemBuilder: (context, i) {
          final index = widget.first + i;
          final bar = widget.byMeasure ? widget.score.measures[index] : null;
          final note = widget.score.notes[bar?.first ?? index];
          return ListTile(
            selected: index == widget.current,
            selectedTileColor: pale,
            title: Row(
              children: [
                Text(widget.byMeasure ? '第 ${index + 1} 小节' : '${index + 1}'),
                const SizedBox(width: 8),
                Flexible(child: JianpuNoteSymbol(note)),
              ],
            ),
            trailing: Text(
              bar == null
                  ? '第 ${note.measure} 小节 · ${formatBeats(note.beats)} 拍'
                  : '${formatBeats(bar.toBeat - bar.fromBeat)} 拍',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
            onTap: () => Navigator.of(context).pop(index),
          );
        },
      ),
    ),
  );
}

class _Strip extends CustomPainter {
  const _Strip(
    this.score,
    this.range,
    this.inset,
    this.byMeasure,
    this.staffMode,
  );
  final bool staffMode;
  final bool byMeasure;
  final Score score;
  final NoteRange range;
  final double inset;
  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width - 2 * inset;
    if (width <= 0) return;
    final notes = score.notes,
        count = byMeasure ? score.measures.length : notes.length;
    final slot = width / count;
    double x(int i) => inset + i * slot;
    const top = 10.0, bottom = 64.0;
    final track = RRect.fromLTRBR(
      inset,
      top,
      size.width - inset,
      bottom,
      const Radius.circular(7),
    );
    final selection = RRect.fromLTRBR(
      x(range.start),
      top,
      x(range.end),
      bottom,
      const Radius.circular(5),
    );
    canvas.drawRRect(track, Paint()..color = paper);
    canvas.drawRRect(selection, Paint()..color = pale);
    final stroke = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final stride = math.max(1, (2 / slot).ceil());
    for (var i = 0; i < count; i += stride) {
      if (byMeasure) {
        final xx = x(i);
        canvas.drawLine(
          Offset(xx, top + 5),
          Offset(xx, bottom - 5),
          Paint()..color = line,
        );
        if (slot >= 24) {
          final label = TextPainter(
            text: TextSpan(
              text: (i + 1).toString(),
              style: mono(13, color: sea),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          label.paint(
            canvas,
            Offset(
              xx + (slot - label.width) / 2,
              (top + bottom - label.height) / 2,
            ),
          );
          label.dispose();
        }
        continue;
      }
      final note = notes[i], selected = i >= range.start && i < range.end;
      final color = selected ? sea : muted.withValues(alpha: .66);
      final center = x(i) + slot / 2;
      if (slot >= 27) {
        final row = JianpuNoteSymbol.lineFor(note, staffMode: staffMode);
        final w = row.notes.single.bounds.width;
        final factor = math.min(
          .82,
          math.min((slot - 3) / w, (bottom - top - 4) / row.height),
        );
        canvas.save();
        canvas.translate(
          center - factor * w / 2,
          (top + bottom - factor * row.height) / 2,
        );
        canvas.scale(factor);
        JianpuNoteSymbol.painter(row).paint(canvas, Size(w, row.height));
        canvas.restore();
        if (i > 0 && note.measure != notes[i - 1].measure) {
          canvas.drawLine(
            Offset(x(i), top + 8),
            Offset(x(i), bottom - 8),
            Paint()..color = muted.withValues(alpha: .42),
          );
        } else {
          canvas.drawLine(
            Offset(x(i), bottom - 6),
            Offset(x(i), bottom),
            Paint()..color = line,
          );
        }
      } else {
        final y = bottom - 9 - ((note.midi ?? 45) - 45).clamp(0, 42) / 42 * 31;
        stroke.color = color;
        if (note.midi != null) {
          final half = math.max(.5, slot * .32);
          canvas.drawLine(
            Offset(center - half, y),
            Offset(center + half, y),
            stroke,
          );
        } else {
          canvas.drawCircle(Offset(center, bottom - 7), 1.1, stroke);
        }
      }
    }
    canvas.drawRRect(
      selection,
      Paint()
        ..color = sea
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    for (final (xx, yy) in [
      (x(range.start), top + 10),
      (x(range.end), bottom - 10),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(xx, yy), width: 15, height: 24),
          const Radius.circular(5),
        ),
        Paint()..color = sea,
      );
      for (final dx in [-2.0, 2.0]) {
        canvas.drawLine(
          Offset(xx + dx, yy - 4),
          Offset(xx + dx, yy + 4),
          Paint()
            ..color = Colors.white
            ..strokeWidth = 1.2,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Strip old) =>
      old.staffMode != staffMode ||
      old.byMeasure != byMeasure ||
      old.score != score ||
      old.range != range;
}

/// Direct selection on the photograph uses the same note indices as the strip.
class ScoreImageSelection extends StatefulWidget {
  const ScoreImageSelection({
    super.key,
    required this.child,
    required this.draft,
    required this.range,
    required this.onChanged,
    this.onInspect,
    this.reviewIndex = -1,
  });
  final Widget child;
  final ScoreDraft draft;
  final NoteRange range;
  final ValueChanged<NoteRange>? onChanged;
  final ValueChanged<int>? onInspect;
  final int reviewIndex;
  @override
  State<ScoreImageSelection> createState() => _ScoreImageSelectionState();
}

class _ScoreImageSelectionState extends State<ScoreImageSelection> {
  int? anchor;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final size = box.biggest;
      final fitted = applyBoxFit(
        BoxFit.contain,
        Size(widget.draft.aspectRatio, 1),
        size,
      );
      final image = Alignment.center.inscribe(
        fitted.destination,
        Offset.zero & size,
      );
      final bounds = [
        for (final b in widget.draft.noteBounds)
          Rect.fromLTRB(
            image.left + b.left * image.width,
            image.top + b.top * image.height,
            image.left + b.right * image.width,
            image.top + b.bottom * image.height,
          ),
      ];
      int nearest(Offset p) {
        var best = 0, distance = double.infinity;
        for (var i = 0; i < bounds.length; i++) {
          final r = bounds[i];
          final dx = p.dx - p.dx.clamp(r.left, r.right),
              dy = p.dy - p.dy.clamp(r.top, r.bottom);
          final d = dx * dx + 4 * dy * dy;
          if (d < distance) {
            best = i;
            distance = d;
          }
        }
        return best;
      }

      void mark(Offset p) {
        if (anchor == null) return;
        final other = nearest(p);
        widget.onChanged?.call((
          start: math.min(anchor!, other),
          end: math.max(anchor!, other) + 1,
        ));
      }

      final enabled = widget.onChanged != null;
      return Semantics(
        label: '原谱图片选段',
        value: '第 ${widget.range.start + 1} 至 ${widget.range.end} 个音符或休止',
        child: GestureDetector(
          key: const ValueKey('score-image-selection'),
          dragStartBehavior: DragStartBehavior.down,
          behavior: HitTestBehavior.opaque,
          onLongPressStart: widget.onInspect == null
              ? null
              : (e) {
                  if (image.contains(e.localPosition)) {
                    widget.onInspect!(nearest(e.localPosition));
                  }
                },
          onTapUp: enabled
              ? (e) {
                  if (image.contains(e.localPosition)) {
                    final n = nearest(e.localPosition);
                    widget.onChanged!((start: n, end: n + 1));
                  }
                }
              : null,
          onPanStart: enabled
              ? (e) {
                  anchor = image.contains(e.localPosition)
                      ? nearest(e.localPosition)
                      : null;
                  mark(e.localPosition);
                }
              : null,
          onPanUpdate: enabled ? (e) => mark(e.localPosition) : null,
          onPanEnd: enabled ? (_) => anchor = null : null,
          onPanCancel: enabled ? () => anchor = null : null,
          child: CustomPaint(
            foregroundPainter: _Highlights(
              bounds,
              widget.range,
              widget.reviewIndex,
            ),
            child: SizedBox.expand(child: widget.child),
          ),
        ),
      );
    },
  );
}

class _Highlights extends CustomPainter {
  const _Highlights(this.bounds, this.range, this.reviewIndex);
  final int reviewIndex;
  final List<Rect> bounds;
  final NoteRange range;
  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = sea.withValues(alpha: .15);
    final edge = Paint()
      ..color = sea.withValues(alpha: .78)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25;
    for (var i = range.start; i < range.end; i++) {
      final box = RRect.fromRectAndRadius(
        bounds[i].inflate(2),
        const Radius.circular(3),
      );
      canvas.drawRRect(box, fill);
      canvas.drawRRect(box, edge);
    }
    if (reviewIndex >= 0 && reviewIndex < bounds.length) {
      canvas.drawRect(
        bounds[reviewIndex].inflate(3),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = accent,
      );
    }
  }

  @override
  bool shouldRepaint(_Highlights old) =>
      old.range != range ||
      old.bounds != bounds ||
      old.reviewIndex != reviewIndex;
}
