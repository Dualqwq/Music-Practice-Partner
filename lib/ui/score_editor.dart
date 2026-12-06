import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../audio/music.dart';
import '../score/sheet.dart';
import 'jianpu_score.dart';
import 'score_review.dart';
import 'source_detail.dart';
import 'style.dart';

enum _Tool { pitch, range, arc }

enum _Scope { line, page, selection }

typedef _Row = ({int page, JianpuLine line, double top, double inset});

String _pitchLabel(String spelling) =>
    spelling.replaceAll('#', '♯').replaceAll('b', '♭');

class ScoreEditorPage extends StatefulWidget {
  const ScoreEditorPage({
    super.key,
    required this.pages,
    required this.tonic,
    required this.legacy,
    required this.onChanged,
    this.initialPage = 0,
    this.initialEvent = 0,
  });
  final List<ScoreSheet> pages;
  final int tonic, initialPage, initialEvent;
  final bool legacy;
  final VoidCallback onChanged;
  @override
  State<ScoreEditorPage> createState() => _ScoreEditorPageState();
}

class _ScoreEditorPageState extends State<ScoreEditorPage> {
  final scroll = ScrollController();
  final scores = <Score>[], edits = <ScoreEdits>[], offsets = <int>[];
  final anchors = <int, SourceNote>{};
  final rows = <_Row>[];
  double layoutWidth = -1;
  static const scale = 1.3;
  int current = 0, left = 0, right = 0;
  _Tool tool = _Tool.pitch;
  _Scope scope = _Scope.selection;
  ArcKind kind = ArcKind.slur;
  SheetArc? selectedArc;
  final contacts = <int, Offset>{};
  int? origin, fixed;
  late ({int left, int right, _Scope scope, SheetArc? arc}) selectionAtDown;
  bool editDrag = false;
  Drag? canvasDrag;
  VelocityTracker? panVelocity;
  double panDistance = 0;
  int previewSteps = 0;
  ScoreNote? pitchPreview;
  bool moved = false, scrolling = false;
  Offset down = Offset.zero, pointer = Offset.zero;
  Timer? autoScroll;
  int get total => offsets.last;
  int pageOf(int index) =>
      offsets.lastIndexWhere((v) => v <= index, offsets.length - 2);
  int get pageIndex => pageOf(current);
  int get local => current - offsets[pageIndex];
  ScoreSheet get sheet => widget.pages[pageIndex];

  @override
  void initState() {
    super.initState();
    refresh();
    final page = widget.initialPage.clamp(0, scores.length - 1);
    select(
      offsets[page] +
          widget.initialEvent.clamp(0, scores[page].notes.length - 1),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => reveal());
  }

  @override
  void dispose() {
    autoScroll?.cancel();
    canvasDrag?.cancel();
    scroll.dispose();
    super.dispose();
  }

  void refresh() {
    scores.clear();
    edits.clear();
    offsets.clear();
    anchors.clear();
    var tonic = widget.tonic, offset = 0;
    for (final p in widget.pages) {
      tonic = p.effectiveTonic(tonic);
      final edit = ScoreEdits(p, tonic, widget.legacy), s = edit.score;
      edits.add(edit);
      scores.add(s);
      offsets.add(offset);
      final heads = s.marks.where((m) => !m.isHold).toList();
      var i = 0;
      for (final n in p.notes) {
        while (i < heads.length && heads[i].end <= n.start) {
          i++;
        }
        if (i < heads.length && heads[i].start < n.end) {
          if (!anchors.containsKey(offset + i) || n.reason != null) {
            anchors[offset + i] = n;
          }
        }
      }
      offset += s.notes.length;
    }
    offsets.add(offset);
    final arcs = <ScoreArc>[];
    for (final p in widget.pages) {
      for (final a in p.arcs) {
        final first = global(a.start), last = global(a.end);
        if (first != null && last != null && first < last) {
          arcs.add(ScoreArc(first, last, a.kind));
        }
      }
    }
    for (var i = 0; i < scores.length; i++) {
      final s = scores[i], base = offsets[i];
      scores[i] = Score(
        s.notes,
        tonic: s.tonic,
        marks: s.marks,
        measures: s.measures,
        arcs: [
          for (final a in arcs)
            if (a.first < offsets[i + 1] && a.last >= base)
              ScoreArc(a.first - base, a.last - base, a.kind),
        ],
      );
    }
    layoutWidth = -1;
  }

  int? global(SheetPoint point) {
    final p = widget.pages.indexOf(point.page), n = point.event;
    return p < 0 || n == null || n >= scores[p].notes.length
        ? null
        : offsets[p] + n;
  }

  void select(int index) {
    current = left = right = index.clamp(0, total - 1);
    selectedArc = null;
  }

  void change(VoidCallback fn, {int? next}) {
    try {
      fn();
      refresh();
      setState(() {
        select(next ?? current);
      });
      widget.onChanged();
    } on FormatException catch (e) {
      tell(context, e.message);
    }
  }

  int rowIndex(int index) => rows.indexWhere(
    (r) =>
        r.page == pageOf(index) &&
        r.line.notes.first.glyph.mark.event <= index - offsets[r.page] &&
        r.line.notes.last.glyph.mark.event >= index - offsets[r.page],
  );
  void reveal() {
    if (!mounted || !scroll.hasClients) return;
    final i = rowIndex(current);
    if (i < 0) return;
    final r = rows[i],
        top = r.top,
        bottom = top + r.inset + r.line.height * scale;
    final h = scroll.position.viewportDimension;
    if (top < scroll.offset || bottom > scroll.offset + h) {
      var target = top - 6;
      if (bottom - top > h) {
        final head = r.line.notes.firstWhere(
          (p) => p.glyph.mark.event == local,
        );
        final pitchY = r.line.staffY(head.glyph.positions.lastOrNull ?? 4);
        target = top + r.inset + pitchY * scale - h / 2;
      }
      scroll.jumpTo(target.clamp(0, scroll.position.maxScrollExtent));
    }
  }

  void go(int index) {
    setState(() => select(index));
    reveal();
  }

  void nextPending() {
    final items = anchors.keys.where((i) => anchors[i]!.reason != null).toList()
      ..sort();
    if (items.isEmpty) {
      tell(context, '全谱待核音已核完');
      return;
    }
    tool = _Tool.pitch;
    go(items.where((i) => i > current).firstOrNull ?? items.first);
  }

  void applySign(int? value) => change(
    () => edits[pageIndex].pitch(local, sign: value, chooseSign: true),
  );
  Future<void> textEdit({bool? before, String? suggestion}) async {
    final edit = edits[pageIndex],
        m = scores[pageIndex].marks.firstWhere(
          (m) => m.event == local && !m.isHold,
        );
    final raw = sheet.text.substring(m.start, m.end);
    final value =
        suggestion ??
        await editScoreReading(
          context,
          before == null ? raw : '1',
          scores[pageIndex].notes[local].head!.tonic,
          title: before == null
              ? null
              : before
              ? '在前面插音'
              : '在后面插音',
        );
    if (value == null || !mounted || (before != null && value.isEmpty)) return;
    final base = offsets[pageIndex];
    try {
      final idx = before == null
          ? edit.replace(local, value)
          : edit.insert(local, value, before: before);
      if (edit.page.text.isEmpty) {
        widget.onChanged();
        Navigator.pop(context);
        return;
      }
      change(() {}, next: base + idx);
      WidgetsBinding.instance.addPostFrameCallback((_) => reveal());
    } on FormatException catch (e) {
      tell(context, e.message);
    }
  }

  void arrange(double width) {
    if (width == layoutWidth) return;
    layoutWidth = width;
    rows.clear();
    var y = 0.0;
    for (var p = 0; p < scores.length; p++) {
      final lines = JianpuLayout.arrange(
        scores[p],
        widget.pages[p].text,
        width / scale,
        staffMode: true,
        spreadStaff: true,
      ).lines;
      for (var i = 0; i < lines.length; i++) {
        final inset = i == 0 ? 29.0 : 0.0;
        rows.add((page: p, line: lines[i], top: y, inset: inset));
        y += inset + lines[i].height * scale;
      }
    }
  }

  Iterable<Offset> arcHandles(JianpuLine line, int base) sync* {
    final arc = selectedArc;
    if (arc == null) return;
    final first = global(arc.start), last = global(arc.end);
    if (first == null || last == null) return;
    for (final curve in line.engraving.curves) {
      if (curve.arc.first + base != first ||
          curve.arc.last + base != last ||
          curve.arc.kind != arc.kind) {
        continue;
      }
      if (!curve.openStart) yield curve.start;
      if (!curve.openEnd) yield curve.end;
    }
  }

  int? hit(Offset at, {bool nearest = false, bool symbolOnly = false}) {
    if (!scroll.hasClients || rows.isEmpty) return null;
    final y = at.dy + scroll.offset;
    var lo = 0, hi = rows.length;
    while (lo + 1 < hi) {
      final mid = (lo + hi) ~/ 2;
      if (rows[mid].top <= y) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final row = rows[lo], notes = row.line.notes, x = at.dx / scale;
    if (!nearest &&
        (y < row.top + row.inset ||
            y > row.top + row.inset + row.line.height * scale ||
            x < notes.first.bounds.left ||
            x > notes.last.bounds.right)) {
      return null;
    }
    final best = notes.reduce(
      (a, b) => (a.x - x).abs() <= (b.x - x).abs() ? a : b,
    );
    final index = offsets[row.page] + best.glyph.mark.event;
    if (symbolOnly) {
      final local = Offset(x, (y - row.top - row.inset) / scale);
      final arc = selectedArc;
      final handle =
          tool == _Tool.arc &&
          arc != null &&
          (global(arc.start) == index || global(arc.end) == index) &&
          arcHandles(
            row.line,
            offsets[row.page],
          ).any((tip) => (tip - local).distance <= 12);
      if (!handle && !row.line.staffNoteTarget(best).contains(local)) {
        return null;
      }
    }
    return index;
  }

  void moveRange(int index) {
    final a = fixed ?? origin!;
    setState(() {
      if (tool == _Tool.range) scope = _Scope.selection;
      left = math.min(a, index);
      right = math.max(a, index);
    });
  }

  void start(PointerDownEvent e) {
    if (e.buttons != kPrimaryButton) return;
    if (contacts.isNotEmpty && e.kind != PointerDeviceKind.touch) return;
    contacts[e.pointer] = e.localPosition;
    if (contacts.length > 1) {
      if (!scrolling) beginScrolling();
      return;
    }
    if (scroll.position.isScrollingNotifier.value) scroll.jumpTo(scroll.offset);
    down = pointer = e.localPosition;
    selectionAtDown = (
      left: left,
      right: right,
      scope: scope,
      arc: selectedArc,
    );
    moved = false;
    previewSteps = 0;
    pitchPreview = null;
    origin = hit(down);
    fixed = null;
    scrolling = false;
    editDrag =
        origin != null &&
        (tool != _Tool.pitch || origin == current) &&
        hit(down, symbolOnly: true) != null;
    if (origin == null) return;
    if (tool == _Tool.arc) {
      final candidates = widget.pages
          .expand((p) => p.arcs)
          .where(
            (a) =>
                a.kind == kind &&
                (global(a.start) == origin || global(a.end) == origin),
          );
      selectedArc = candidates.contains(selectedArc)
          ? selectedArc
          : candidates.firstOrNull;
      final arc = selectedArc;
      if (arc != null) {
        fixed = global(global(arc.start) == origin ? arc.end : arc.start);
      }
    }
  }

  void discardEditGesture() {
    autoScroll?.cancel();
    autoScroll = null;
    origin = fixed = null;
    previewSteps = 0;
    pitchPreview = null;
    left = selectionAtDown.left;
    right = selectionAtDown.right;
    scope = selectionAtDown.scope;
    selectedArc = selectionAtDown.arc;
  }

  void beginScrolling() {
    scrolling = true;
    setState(discardEditGesture);
  }

  void pan(PointerMoveEvent e, double dy) {
    if (dy == 0 || !scroll.hasClients) return;
    if (canvasDrag == null) {
      panDistance = 0;
      panVelocity = VelocityTracker.withKind(e.kind);
      canvasDrag = scroll.position.drag(
        DragStartDetails(
          globalPosition: e.position,
          kind: e.kind,
          sourceTimeStamp: e.timeStamp,
        ),
        () => canvasDrag = null,
      );
    }
    panDistance += dy;
    panVelocity!.addPosition(e.timeStamp, Offset(0, panDistance));
    canvasDrag!.update(
      DragUpdateDetails(
        globalPosition: e.position,
        sourceTimeStamp: e.timeStamp,
        delta: Offset(0, dy),
        primaryDelta: dy,
      ),
    );
  }

  void finishPan(PointerEvent e) {
    final drag = canvasDrag, tracker = panVelocity;
    panVelocity = null;
    if (drag == null || tracker == null) return;
    if (e is PointerCancelEvent) {
      drag.cancel();
      return;
    }
    tracker.addPosition(e.timeStamp, Offset(0, panDistance));
    final physics = scroll.position.physics;
    final velocity = tracker.getVelocity().pixelsPerSecond.dy;
    final speed =
        e.kind == PointerDeviceKind.touch &&
            velocity.abs() >= physics.minFlingVelocity
        ? velocity
              .clamp(-physics.maxFlingVelocity, physics.maxFlingVelocity)
              .toDouble()
        : 0.0;
    drag.end(
      DragEndDetails(
        primaryVelocity: speed,
        velocity: Velocity(pixelsPerSecond: Offset(0, speed)),
      ),
    );
  }

  void shiftScroll(double dy) {
    if (scroll.hasClients) {
      scroll.jumpTo(
        (scroll.offset + dy).clamp(0, scroll.position.maxScrollExtent),
      );
    }
  }

  void move(PointerMoveEvent e) {
    final previous = contacts[e.pointer];
    if (previous == null) return;
    final at = e.localPosition, delta = at - down;
    contacts[e.pointer] = at;
    if (scrolling) {
      // A contact contributes its share of the centroid movement. Adding or
      // lifting a finger never changes the offset by itself.
      pan(e, (at.dy - previous.dy) / contacts.length);
      return;
    }
    if (!moved && delta.distance < 4) return;
    moved = true;
    if (!editDrag) {
      beginScrolling();
      pan(e, delta.dy);
    } else if (tool == _Tool.pitch) {
      final steps = (-delta.dy / (4 * scale)).round().clamp(-42, 42);
      if (steps != previewSteps) {
        ScoreNote? projected;
        if (steps != 0) {
          try {
            projected = edits[pageIndex].previewPitch(
              scores[pageIndex],
              local,
              steps: steps,
            );
          } on FormatException {
            // The note would cross a chord voice or the playable pitch range.
          }
        }
        setState(() {
          previewSteps = steps;
          pitchPreview = projected;
        });
      }
    } else {
      moveRange(hit(at, nearest: true)!);
      autoScroll ??= Timer.periodic(const Duration(milliseconds: 24), (_) {
        if (!mounted || !scroll.hasClients || origin == null) return;
        final h = scroll.position.viewportDimension, y = pointer.dy;
        final amount = y < 28
            ? -(28 - y).clamp(0, 22)
            : y > h - 28
            ? (y - h + 28).clamp(0, 22)
            : 0;
        if (amount != 0) {
          shiftScroll(amount.toDouble());
          moveRange(hit(pointer, nearest: true)!);
        }
      });
    }
    pointer = at;
  }

  void end(PointerEvent e) {
    if (contacts.remove(e.pointer) == null || contacts.isNotEmpty) return;
    if (scrolling) {
      finishPan(e);
      scrolling = false;
      return;
    }
    if (e is PointerCancelEvent) {
      setState(discardEditGesture);
      return;
    }
    final from = origin, delta = previewSteps, wasMove = moved;
    autoScroll?.cancel();
    autoScroll = null;
    origin = null;
    previewSteps = 0;
    pitchPreview = null;
    if (from == null) {
      setState(() {});
      return;
    }
    if (!wasMove) {
      if (tool == _Tool.arc && selectedArc != null) {
        setState(() {
          current = from;
          left = global(selectedArc!.start)!;
          right = global(selectedArc!.end)!;
        });
      } else {
        setState(() => select(from));
      }
    } else if (tool == _Tool.pitch && delta != 0) {
      change(() => edits[pageIndex].pitch(local, steps: delta));
    } else if (tool == _Tool.arc && left < right) {
      saveArc();
    } else {
      setState(() {
        current = left;
      });
    }
  }

  void saveArc() {
    final a = left, b = right, old = selectedArc;
    final pa = pageOf(a), pb = pageOf(b);
    final first = a - offsets[pa], last = b - offsets[pb];
    if (kind == ArcKind.tie) {
      final reference = scores[pa].notes[first].pitches;
      for (var i = a; i <= b; i++) {
        final p = pageOf(i), pitches = scores[p].notes[i - offsets[p]].pitches;
        if (reference.isEmpty || reference.join(',') != pitches.join(',')) {
          tell(context, '延音线两端及中间须为相同音高，可改用连弓线');
          return;
        }
      }
    }
    old?.start.page.arcs.remove(old);
    final page = widget.pages[pa];
    final arc = page.arcs
        .where(
          (v) => v.kind == kind && global(v.start) == a && global(v.end) == b,
        )
        .firstOrNull;
    if (arc == null) page.link(first, widget.pages[pb], last, kind);
    page.structurallyEdited = true;
    widget.pages[pb].structurallyEdited = true;
    refresh();
    setState(() {
      current = a;
      selectedArc = arc ?? page.arcs.last;
    });
    widget.onChanged();
  }

  NoteRange scoped() {
    if (scope == _Scope.page) {
      return (start: offsets[pageIndex], end: offsets[pageIndex + 1]);
    }
    if (scope == _Scope.line && rowIndex(current) >= 0) {
      final r = rows[rowIndex(current)];
      return (
        start: offsets[r.page] + r.line.notes.first.glyph.mark.event,
        end: offsets[r.page] + r.line.notes.last.glyph.mark.event + 1,
      );
    }
    return (start: left, end: right + 1);
  }

  Future<void> signatures() async {
    final range = scoped(),
        sig = edits[pageIndex].signature(scores[pageIndex].notes[local]);
    final choice = await showDialog<_SignatureChoice>(
      context: context,
      builder: (_) => _SignatureDialog(sig, range.end - range.start),
    );
    if (choice == null || !mounted) return;
    final ranges = <(ScoreEdits, NoteRange, double)>[];
    var phase = 0.0;
    for (var p = pageOf(range.start); p <= pageOf(range.end - 1); p++) {
      final segment = (
        start: math.max(0, range.start - offsets[p]),
        end: math.min(scores[p].notes.length, range.end - offsets[p]),
      );
      ranges.add((edits[p], segment, phase));
      if (choice.n != null) {
        final length = choice.n! * 4 / choice.d!;
        for (final n in scores[p].notes.getRange(segment.start, segment.end)) {
          phase = (phase + n.beats) % length;
        }
        if (length - phase < 1e-8 || phase < 1e-8) phase = 0;
      }
    }
    void apply(ScoreEdits e, NoteRange r, double phase) => e.changeSignatures(
      r,
      beatOffset: phase,
      fifths: choice.key,
      numerator: choice.n,
      denominator: choice.d,
    );
    change(() {
      // Validate every affected page before changing the first one.
      for (final (e, r, phase) in ranges) {
        final copy = ScoreSheet.fromText(e.page.name, e.page.text)
          ..staffOverride = e.page.staff;
        for (final x in e.page.indexed(e.page.signatures).entries) {
          copy.signatures[copy.point(x.key)] = x.value;
        }
        for (final x in e.page.indexed(e.page.accidentals).entries) {
          copy.accidentals[copy.point(x.key)] = x.value;
        }
        apply(ScoreEdits(copy, e.tonic, e.legacy), r, phase);
      }
      for (final (e, r, phase) in ranges) {
        apply(e, r, phase);
      }
      final next = pageOf(range.end - 1) + 1;
      if (choice.n != null &&
          next < widget.pages.length &&
          range.end == offsets[next]) {
        widget.pages[next].joinsPreviousBar = false;
      }
    });
  }

  Future<void> inspect() async {
    final n = anchors[current];
    if (n == null) {
      await textEdit();
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  n.reason ?? '原谱读法',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                if (sheet.file != null && !n.box.isEmpty)
                  SizedBox(
                    height: 135,
                    child: SourceDetail(
                      file: sheet.file!.path,
                      aspect: sheet.draft.aspectRatio,
                      box: n.box,
                    ),
                  ),
                if (n.alternative != null)
                  TextButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      textEdit(suggestion: n.alternative);
                    },
                    child: Text('采用备选读法 ${n.alternative}'),
                  ),
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    textEdit();
                  },
                  child: const Text('修改当前读法'),
                ),
                if (n.reason != null)
                  FilledButton(
                    onPressed: () {
                      if (sheet.text.substring(n.start, n.end).contains('?')) {
                        tell(ctx, '请先修正问号');
                        return;
                      }
                      Navigator.pop(ctx);
                      change(() => sheet.approve(n));
                      nextPending();
                    },
                    child: const Text('确认并继续'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> pageText() async {
    var text = sheet.text;
    String? error;
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (_, redraw) => AlertDialog(
          title: Text('编辑第 ${pageIndex + 1} 页文字'),
          content: SizedBox(
            width: 480,
            child: TextFormField(
              initialValue: text,
              minLines: 3,
              maxLines: 9,
              decoration: InputDecoration(labelText: '乐谱原文', errorText: error),
              onChanged: (v) => text = v,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  if (text.trim().isNotEmpty) {
                    Score.parse(
                      text,
                      tonic: edits[pageIndex].tonic,
                      legacyDots: edits[pageIndex].legacy,
                      allowUnknown: true,
                    );
                  }
                  Navigator.pop(ctx, text);
                } on FormatException catch (e) {
                  redraw(() => error = e.message);
                }
              },
              child: const Text('应用修改'),
            ),
          ],
        ),
      ),
    );
    if (value == null || !mounted || value == sheet.text) return;
    sheet.edit(value);
    if (value.trim().isEmpty) {
      widget.onChanged();
      Navigator.pop(context);
      return;
    }
    change(() {});
  }

  Future<void> pagePhoto() async {
    final file = sheet.file;
    if (file == null) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                tooltip: '关闭原图',
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close),
              ),
            ),
            Expanded(
              child: InteractiveViewer(
                maxScale: 6,
                child: Image.file(File(file.path), fit: BoxFit.contain),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final n = scores[pageIndex].notes[local],
        sig = edits[pageIndex].signature(n);
    final preview = pitchPreview;
    final previewPosition = preview == null
        ? null
        : sig.writtenPitches(preview).last.degree - sig.bottomDegree;
    final count = anchors.values.where((n) => n.reason != null).length;
    Widget action(String text, IconData icon, VoidCallback? fn) =>
        TextButton.icon(
          onPressed: fn,
          icon: Icon(icon, size: 17),
          label: Text(text),
        );
    return Scaffold(
      appBar: AppBar(
        title: const Text('乐谱修改器'),
        actions: [
          PopupMenuButton<String>(
            tooltip: '本页操作',
            onSelected: (v) => v == 'text' ? pageText() : pagePhoto(),
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'text', child: Text('编辑本页文字')),
              if (sheet.file != null)
                const PopupMenuItem(value: 'photo', child: Text('查看本页原图')),
            ],
          ),
          IconButton(
            tooltip: '上一音',
            onPressed: current > 0 ? () => go(current - 1) : null,
            icon: const Icon(Icons.navigate_before),
          ),
          IconButton(
            tooltip: '下一音',
            onPressed: current + 1 < total ? () => go(current + 1) : null,
            icon: const Icon(Icons.navigate_next),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
              child: Wrap(
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<_Tool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: _Tool.pitch, label: Text('改音')),
                      ButtonSegment(value: _Tool.range, label: Text('选段')),
                      ButtonSegment(value: _Tool.arc, label: Text('连线')),
                    ],
                    selected: {tool},
                    onSelectionChanged: (v) => setState(() {
                      tool = v.single;
                      selectedArc = null;
                    }),
                  ),
                  if (scores.length > 1)
                    DropdownButton<int>(
                      value: pageIndex,
                      items: [
                        for (var i = 0; i < scores.length; i++)
                          DropdownMenuItem(
                            value: i,
                            child: Text('第 ${i + 1} 页'),
                          ),
                      ],
                      onChanged: (p) {
                        if (p != null) go(offsets[p]);
                      },
                    ),
                  if (count > 0)
                    action('待核 $count', Icons.flag_outlined, nextPending),
                ],
              ),
            ),
            Expanded(
              child: _EditorScrollSurface(
                key: const ValueKey('score-editor-canvas'),
                controller: scroll,
                child: LayoutBuilder(
                  builder: (_, box) {
                    final w = box.maxWidth;
                    arrange(w);
                    return Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: start,
                      onPointerMove: move,
                      onPointerUp: end,
                      onPointerCancel: end,
                      child: ListView.builder(
                        controller: scroll,
                        itemCount: rows.length,
                        itemExtentBuilder: (i, _) {
                          final row = rows.elementAtOrNull(i);
                          return row == null
                              ? null
                              : row.inset + row.line.height * scale;
                        },
                        itemBuilder: (_, i) {
                          final r = rows[i], base = offsets[r.page];
                          final highlight = tool == _Tool.range
                              ? scoped()
                              : (start: left, end: right + 1);
                          final range = (
                            start: highlight.start - base,
                            end: highlight.end - base,
                          );
                          final m = r.line.notes
                              .where(
                                (v) => v.glyph.mark.event == current - base,
                              )
                              .firstOrNull;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (r.inset > 0)
                                SizedBox(
                                  height: r.inset,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Padding(
                                      padding: const EdgeInsets.only(left: 11),
                                      child: Text(
                                        '第 ${r.page + 1} 页  ·  ${widget.pages[r.page].name}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: muted,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              SizedBox(
                                height: r.line.height * scale,
                                child: FittedBox(
                                  fit: BoxFit.fill,
                                  child: SizedBox(
                                    width: w / scale,
                                    height: r.line.height,
                                    child: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        Positioned.fill(
                                          child: CustomPaint(
                                            key: ValueKey('editor-staff-$i'),
                                            painter: JianpuLinePainter(
                                              r.line,
                                              const TextSelection.collapsed(
                                                offset: -1,
                                              ),
                                              range,
                                              (m) => go(base + m.event),
                                              pendingEvents: {
                                                for (final note in r.line.notes)
                                                  if (anchors[base +
                                                              note
                                                                  .glyph
                                                                  .mark
                                                                  .event]
                                                          ?.reason !=
                                                      null)
                                                    note.glyph.mark.event,
                                              },
                                            ),
                                          ),
                                        ),
                                        if (tool == _Tool.arc &&
                                            selectedArc != null)
                                          for (final tip in arcHandles(
                                            r.line,
                                            base,
                                          ))
                                            Positioned(
                                              left: tip.dx - 4,
                                              top: tip.dy - 4,
                                              child: IgnorePointer(
                                                child: Container(
                                                  width: 8,
                                                  height: 8,
                                                  decoration:
                                                      const BoxDecoration(
                                                        shape: BoxShape.circle,
                                                        color: sea,
                                                      ),
                                                ),
                                              ),
                                            ),
                                        if (m != null &&
                                            previewPosition != null)
                                          Positioned(
                                            left: m.x - 5,
                                            top:
                                                r.line.staffY(previewPosition) -
                                                3,
                                            child: Container(
                                              width: 10,
                                              height: 7,
                                              decoration: const BoxDecoration(
                                                color: accent,
                                                borderRadius: BorderRadius.all(
                                                  Radius.elliptical(6, 4),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            ),
            const Divider(height: 1),
            _EditorControls(
              child: Column(
                children: [
                  Text(
                    '第 ${pageIndex + 1} 页 · 第 ${n.measure} 小节 · ${sig.numerator}/${sig.denominator} · 1 = ${_pitchLabel(sig.tonicWithOctave(n.head?.tonic ?? edits[pageIndex].tonic))}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: sea,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  _SelectedNoteReadings(pitchPreview ?? n, sig),
                  if (tool == _Tool.pitch) ...[
                    const Text(
                      '单指滑动谱面翻页，拖动已选音改音高。双指可在任意音符上翻页。',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    Wrap(
                      spacing: 6,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final sign in <(String, int?)>[
                          ('无记号', null),
                          ('升号', 1),
                          ('降号', -1),
                          ('还原', 0),
                        ])
                          ChoiceChip(
                            label: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (sign.$2 != null)
                                  StaffAccidentalIcon(sign.$2!),
                                Text(sign.$1),
                              ],
                            ),
                            selected: n.printedAccidental == sign.$2,
                            onSelected: (_) => applySign(sign.$2),
                          ),
                      ],
                    ),
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        action(
                          '前插音',
                          Icons.first_page,
                          () => textEdit(before: true),
                        ),
                        action(
                          '后插音',
                          Icons.last_page,
                          () => textEdit(before: false),
                        ),
                        action('修改读法', Icons.edit_outlined, () => textEdit()),
                        if (anchors.containsKey(current))
                          action('原谱核对', Icons.image_outlined, inspect),
                      ],
                    ),
                  ] else if (tool == _Tool.range) ...[
                    Text(
                      '已选 ${scoped().end - scoped().start} 音，拖过音符选段，双指上下翻页。',
                      style: const TextStyle(fontSize: 12, color: muted),
                    ),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        DropdownButton<_Scope>(
                          value: scope,
                          items: const [
                            DropdownMenuItem(
                              value: _Scope.line,
                              child: Text('本行'),
                            ),
                            DropdownMenuItem(
                              value: _Scope.page,
                              child: Text('本页'),
                            ),
                            DropdownMenuItem(
                              value: _Scope.selection,
                              child: Text('拖动选段'),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => scope = v);
                          },
                        ),
                        action('修改拍号 / 调号', Icons.tune, signatures),
                      ],
                    ),
                  ] else ...[
                    const Text(
                      '从起音拖到末音，拖动端点可调整连线。双指上下翻页。',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        DropdownButton<ArcKind>(
                          value: kind,
                          items: const [
                            DropdownMenuItem(
                              value: ArcKind.slur,
                              child: Text('连弓线'),
                            ),
                            DropdownMenuItem(
                              value: ArcKind.tie,
                              child: Text('同音延音线'),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() {
                                kind = v;
                                selectedArc = null;
                              });
                            }
                          },
                        ),
                        action(
                          '移除连线',
                          Icons.link_off,
                          selectedArc == null
                              ? null
                              : () => change(() {
                                  selectedArc!.start.page.arcs.remove(
                                    selectedArc,
                                  );
                                  sheet.structurallyEdited = true;
                                }),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EditorScrollSurface extends StatelessWidget {
  const _EditorScrollSurface({
    super.key,
    required this.controller,
    required this.child,
  });
  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    // Direct contacts can also edit notes. Wheel and trackpad events use the list.
    behavior: ScrollConfiguration.of(context).copyWith(
      scrollbars: false,
      dragDevices: const {PointerDeviceKind.trackpad},
    ),
    child: RawScrollbar(
      controller: controller,
      interactive: true,
      thumbVisibility: true,
      trackVisibility: true,
      scrollbarOrientation: ScrollbarOrientation.right,
      thickness: 10,
      minThumbLength: 40,
      crossAxisMargin: 2,
      mainAxisMargin: 2,
      radius: const Radius.circular(5),
      thumbColor: muted,
      trackColor: line,
      trackBorderColor: Colors.transparent,
      child: ColoredBox(
        color: card,
        // Keep the thumb's expanded touch target outside the note gesture area.
        child: Padding(padding: const EdgeInsets.only(right: 32), child: child),
      ),
    ),
  );
}

class _EditorControls extends StatelessWidget {
  const _EditorControls({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .48,
    ),
    child: SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 7),
      child: child,
    ),
  );
}

class _SelectedNoteReadings extends StatelessWidget {
  const _SelectedNoteReadings(this.note, this.signature);
  final ScoreNote note;
  final StaffSignature signature;

  @override
  Widget build(BuildContext context) {
    final names = signature.spell(note);
    final caption = names.isEmpty
        ? (note.label.startsWith('?') ? '待辨音' : '休止符')
        : names.map(_pitchLabel).join(' · ');
    Widget reading(ScoreDisplay mode, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(fontSize: 13, color: muted)),
        const SizedBox(width: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 136),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: JianpuNoteSymbol(note, mode: mode, height: 43),
          ),
        ),
        if (mode == ScoreDisplay.staff) ...[
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              caption,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
          ),
        ],
      ],
    );
    return Wrap(
      spacing: 20,
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        reading(ScoreDisplay.numbered, '简谱'),
        reading(ScoreDisplay.staff, '五线谱'),
      ],
    );
  }
}

typedef _SignatureChoice = ({int? key, int? n, int? d});

class _SignatureDialog extends StatefulWidget {
  const _SignatureDialog(this.signature, this.count);
  final StaffSignature signature;
  final int count;
  @override
  State<_SignatureDialog> createState() => _SignatureDialogState();
}

class _SignatureDialogState extends State<_SignatureDialog> {
  late int numer = widget.signature.numerator,
      denom = widget.signature.denominator,
      fifths = widget.signature.fifths;
  bool meter = true, keyChange = false;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('修改拍号与调号'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('应用于 ${widget.count} 个音符或休止'),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('改拍号并重分小节'),
            value: meter,
            onChanged: (v) => setState(() => meter = v!),
          ),
          if (meter)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButton<int>(
                  value: numer,
                  items: [
                    for (var i = 1; i <= 32; i++)
                      DropdownMenuItem(value: i, child: Text('$i')),
                  ],
                  onChanged: (v) => setState(() => numer = v!),
                ),
                const Text('  /  '),
                DropdownButton<int>(
                  value: denom,
                  items: [
                    for (final i in [1, 2, 4, 8, 16, 32])
                      DropdownMenuItem(value: i, child: Text('$i')),
                  ],
                  onChanged: (v) => setState(() => denom = v!),
                ),
              ],
            ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('改调号'),
            value: keyChange,
            onChanged: (v) => setState(() => keyChange = v!),
          ),
          if (keyChange)
            DropdownButton<int>(
              value: fifths,
              items: [
                for (var i = -7; i <= 7; i++)
                  DropdownMenuItem(
                    value: i,
                    child: Text(
                      '${StaffSignature(fifths: i).tonicName} 调  ·  ${i == 0
                          ? '无升降'
                          : i > 0
                          ? '$i 个升号'
                          : '${-i} 个降号'}',
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => fifths = v!),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: !meter && !keyChange
            ? null
            : () => Navigator.pop(context, (
                key: keyChange ? fifths : null,
                n: meter ? numer : null,
                d: meter ? denom : null,
              )),
        child: const Text('应用到谱面'),
      ),
    ],
  );
}
