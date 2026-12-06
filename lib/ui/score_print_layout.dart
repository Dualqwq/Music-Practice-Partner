import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../audio/music.dart';
import '../score/print_source.dart';
import 'jianpu_score.dart';

enum PrintFormat { png, pdf }

enum PrintLayout { paged, continuous }

enum PrintPaper {
  a4('A4', 210, 297),
  a5('A5', 148, 210),
  letter('Letter', 215.9, 279.4);

  const PrintPaper(this.label, this.widthMm, this.heightMm);
  final String label;
  final double widthMm, heightMm;
}

class ScorePrintOptions {
  const ScorePrintOptions({
    this.notation = ScoreDisplay.numbered,
    this.format = PrintFormat.pdf,
    this.layout = PrintLayout.paged,
    this.paper = PrintPaper.a4,
    this.landscape = false,
    this.imageWidth = 1600,
  });
  final ScoreDisplay notation;
  final PrintFormat format;
  final PrintLayout layout;
  final PrintPaper paper;
  final bool landscape;
  final int imageWidth;
  bool get continuous => layout == PrintLayout.continuous;
  double get widthMm => landscape ? paper.heightMm : paper.widthMm;
  double get heightMm => landscape ? paper.widthMm : paper.heightMm;
  double get widthPoints => widthMm * 72 / 25.4;
  int get pixels =>
      format == PrintFormat.png ? imageWidth : (widthMm * 300 / 25.4).round();
  double get layoutWidth => format == PrintFormat.pdf
      ? widthPoints * (notation == ScoreDisplay.numbered ? 2.08 : 1.82)
      : (imageWidth / (notation == ScoreDisplay.numbered ? 1.5 : 1.7)).clamp(
          360.0,
          1650.0,
        );
  String get extension => format == PrintFormat.pdf
      ? 'pdf'
      : continuous
      ? 'png'
      : 'zip';
}

class PrintSystem {
  const PrintSystem(this.line, this.signature, this.change, this.endOfPiece);
  final JianpuLine line;
  final StaffSignature signature;
  final bool change, endOfPiece;
}

class PrintRow {
  const PrintRow(this.system, this.y, this.caption, this.scale);
  final PrintSystem system;
  final double y, scale;
  final bool caption;
}

class ScorePrintPage {
  const ScorePrintPage(this.size, this.rows, this.index);
  final Size size;
  final List<PrintRow> rows;
  final int index;
}

class ScorePrintPlan {
  ScorePrintPlan._(this.source, this.options, this.margin, this.pages);
  final PrintSource source;
  final ScorePrintOptions options;
  final double margin;
  final List<ScorePrintPage> pages;

  factory ScorePrintPlan.arrange(
    PrintSource source,
    List<int> selection,
    ScorePrintOptions options,
  ) {
    if (selection.isEmpty) throw const FormatException('请至少选择一页原谱');
    final width = options.layoutWidth,
        height = width * options.heightMm / options.widthMm;
    final margin = (width * .063).clamp(31.0, 65.0);
    final content = width - 2 * margin;
    final systems = <PrintSystem>[];
    final staff = options.notation == ScoreDisplay.staff;
    final ends = [
      for (var i = 0; i < selection.length; i++)
        if (i + 1 == selection.length || selection[i + 1] != selection[i] + 1)
          selection[i],
    ];
    final starts = [
      for (var i = 0; i < selection.length; i++)
        if (i == 0 || selection[i] != selection[i - 1] + 1) selection[i],
    ];
    for (final (index, section)
        in source.sections(selection, options.notation).indexed) {
      final next = ends[index] + 1;
      final continues =
          next < source.pages.length &&
          source.pages[next].firstBar == section.marks.last.measure;
      final paired = section.notes.any((n) => n.voices != null);
      final offset = source.pages[starts[index]].eventOffset;
      final rests = <int, int>{};
      for (final run in source.rests) {
        final first = math.max(0, run.first - offset);
        final end = math.min(
          section.notes.length,
          run.first + run.count - offset,
        );
        if (end - first > 1 &&
            section.notes
                .getRange(first, end)
                .every(
                  (n) =>
                      n.midi == null &&
                      n.voices == null &&
                      n.staff == section.notes[first].staff,
                )) {
          rests[first] = end - first;
        }
      }
      final lines = JianpuLayout.arrange(
        paired ? printVoice(section, upper: true) : section,
        continues ? '' : '|',
        content,
        reflow: true,
        staffMode: staff,
        spreadStaff: staff,
        multiRests: rests,
        lowerVoice: paired ? printVoice(section, upper: false) : null,
      ).lines;
      StaffSignature? prior;
      var pairedPreviously = false;
      for (final line in lines) {
        final sig = line.notes.first.glyph.keySignature;
        systems.add(
          PrintSystem(
            line,
            sig,
            sig != prior || (staff && (line.lower != null) != pairedPreviously),
            false,
          ),
        );
        pairedPreviously = line.lower != null;
        prior = sig;
      }
    }
    if (systems.isEmpty) throw const FormatException('所选原谱页没有可排版的音符');
    if (selection.last == source.pages.length - 1) {
      final last = systems.removeLast();
      systems.add(PrintSystem(last.line, last.signature, last.change, true));
    }
    final pages = <ScorePrintPage>[];
    var rows = <PrintRow>[];
    // Reserve a title / running head above the music and space for the folio below.
    double top(int page) => page == 0 ? margin * .75 + 82 : margin * .7 + 35;
    var y = top(0);
    void finish() {
      final pageHeight = options.continuous ? y + margin * .75 + 16 : height;
      pages.add(ScorePrintPage(Size(width, pageHeight), rows, pages.length));
      rows = [];
      y = top(pages.length);
    }

    for (final system in systems) {
      var caption = !staff && system.change && rows.isNotEmpty;
      final gap = staff ? 15.0 : 13.0;
      if (!options.continuous &&
          rows.isNotEmpty &&
          y + (caption ? 25 : 0) + system.line.systemHeight >
              height - margin - 16) {
        finish();
        caption = false;
      }
      // Numbered notation includes the current signature in every page header.
      if (caption) y += 25;
      final scale = options.continuous
          ? 1.0
          : math.min(
              1.0,
              (height - margin - 16 - y) / system.line.systemHeight,
            );
      rows.add(PrintRow(system, y, caption, scale));
      y += system.line.systemHeight * scale + gap;
    }
    if (rows.isNotEmpty) finish();
    // Avoid leaving one system on a separate sheet when the preceding sheet
    // can give up a system without creating a second orphan.
    if (pages.length > 1) {
      final last = pages.last, previous = pages[pages.length - 2];
      if (last.rows.length == 1 && previous.rows.length >= 3) {
        final moved = previous.rows.last, tail = last.rows.single;
        final firstY = top(last.index), caption = !staff && tail.system.change;
        final secondY =
            firstY +
            moved.system.line.systemHeight +
            (staff ? 15 : 13) +
            (caption ? 25 : 0);
        if (secondY + tail.system.line.systemHeight <= height - margin - 16) {
          pages[previous.index] = ScorePrintPage(
            previous.size,
            previous.rows.sublist(0, previous.rows.length - 1),
            previous.index,
          );
          pages[last.index] = ScorePrintPage(last.size, [
            PrintRow(moved.system, firstY, false, 1),
            PrintRow(tail.system, secondY, caption, 1),
          ], last.index);
        }
      }
    }
    // On a printed score a substantial final page shares its spare space
    // between systems. A short excerpt and a continuous image stay compact.
    if (!options.continuous) {
      for (var i = 0; i < pages.length; i++) {
        final p = pages[i], rows = p.rows;
        if (rows.length < 5) continue;
        final last = rows.last,
            inkEnd = last.y + last.system.line.systemHeight * last.scale;
        if (inkEnd < height * .46) continue;
        final spread = ((height - margin - 18 - inkEnd) / (rows.length - 1))
            .clamp(0.0, 62.0);
        pages[i] = ScorePrintPage(p.size, [
          for (final (n, row) in rows.indexed)
            PrintRow(row.system, row.y + n * spread, row.caption, row.scale),
        ], i);
      }
    }
    return ScorePrintPlan._(source, options, margin, pages);
  }

  static const _black = Color(0xff1a1a1a), _gray = Color(0xff5b5b5b);
  static const _grayInk = ColorFilter.matrix([
    .13,
    .44,
    .04,
    0,
    0,
    .13,
    .44,
    .04,
    0,
    0,
    .13,
    .44,
    .04,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);
  static double _text(
    Canvas canvas,
    String text,
    Rect box,
    double size, {
    TextAlign align = TextAlign.left,
    bool bold = false,
    bool italic = false,
    Color color = _black,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'Edwin',
          fontFamilyFallback: const ['ScoreSong', 'Bravura'],
          fontSize: size,
          height: 1.15,
          fontWeight: bold ? FontWeight.w500 : FontWeight.normal,
          fontStyle: italic ? FontStyle.italic : FontStyle.normal,
          letterSpacing: bold ? 1.2 : 0,
          color: color,
        ),
      ),
      textAlign: align,
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(minWidth: box.width, maxWidth: box.width);
    painter.paint(canvas, Offset(box.left, box.center.dy - painter.height / 2));
    final advance = painter.maxIntrinsicWidth;
    painter.dispose();
    return advance;
  }

  /// Both the preview and the raster encoder call this with the same page.
  /// A clip in page coordinates keeps long-score exports proportional to each strip.
  void paint(Canvas canvas, ScorePrintPage page, Rect visible) {
    final w = page.size.width, h = page.size.height, inner = w - 2 * margin;
    final first = page.index == 0,
        staff = options.notation == ScoreDisplay.staff;
    canvas.drawRect(visible, Paint()..color = Colors.white);
    String signature(StaffSignature s) =>
        '1 = ${s.tonicName.replaceAll('b', '♭').replaceAll('#', '♯')}     ${s.numerator}/${s.denominator}';
    if (visible.top < page.rows.first.y) {
      final top = first ? margin * .70 : margin * .42;
      _text(
        canvas,
        source.title,
        Rect.fromLTWH(margin, top, inner, first ? 40 : 27),
        first ? 34 : 17,
        align: TextAlign.center,
        bold: first,
      );
      final sig = page.rows.first.system.signature;
      final metaY = first ? top + 55 : page.rows.first.y - 22;
      var x = margin + 5;
      if (!staff) {
        x +=
            _text(
              canvas,
              signature(sig),
              Rect.fromLTWH(x, metaY, inner - 5, 20),
              15,
            ) +
            25;
      }
      if (first) {
        // The metronome mark must also print on devices without a musical text font.
        final pen = Paint()..color = _black;
        canvas.save();
        canvas.translate(x + 4, metaY + 14);
        canvas.rotate(-.35);
        canvas.drawOval(
          Rect.fromCenter(center: Offset.zero, width: 8, height: 5.6),
          pen,
        );
        canvas.restore();
        canvas.drawLine(
          Offset(x + 7.3, metaY + 13.6),
          Offset(x + 7.3, metaY + 2),
          pen..strokeWidth = 1.25,
        );
        _text(
          canvas,
          '= ${source.bpm}',
          Rect.fromLTWH(x + 12, metaY, 75, 20),
          15,
        );
      }
    }
    var low = 0, high = page.rows.length;
    while (low < high) {
      final mid = (low + high) ~/ 2, row = page.rows[mid];
      if (row.y + row.system.line.systemHeight * row.scale < visible.top) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    for (var i = low; i < page.rows.length; i++) {
      final row = page.rows[i];
      final system = row.system, line = system.line;
      if (row.y - 25 > visible.bottom) break;
      if (row.caption) {
        _text(
          canvas,
          signature(system.signature),
          Rect.fromLTWH(margin + 5, row.y - 24, inner, 22),
          15,
          bold: true,
        );
      }
      _text(
        canvas,
        '${line.notes.first.glyph.mark.measure}',
        Rect.fromLTWH(1, row.y + line.y * row.scale - 10, margin - 6, 18),
        11,
        color: _gray,
        italic: true,
        align: TextAlign.right,
      );
      canvas.save();
      canvas.translate(margin, row.y);
      canvas.scale(row.scale);
      final lower = line.lower;
      final bounds = Rect.fromLTWH(-8, 0, inner + 8, line.systemHeight);
      canvas.saveLayer(bounds, Paint()..colorFilter = _grayInk);
      void drawLine(JianpuLine line) {
        JianpuLinePainter(
          line,
          const TextSelection.collapsed(offset: -1),
          null,
          null,
          showMeter: system.change,
        ).paint(canvas, Size(inner, line.height));
        if (system.endOfPiece) {
          final last = line.notes.last;
          final x = last.bounds.right + (staff ? .5 : -1);
          final span = staff ? 16.0 : 13.0;
          canvas.drawLine(
            Offset(x, line.y - span),
            Offset(x, line.y + span),
            Paint()
              ..color = _black
              ..strokeWidth = 3.0,
          );
        }
      }

      drawLine(line);
      if (lower != null) {
        final offset = line.height + 2;
        final top = line.y - (staff ? 16 : 12),
            bottom = offset + lower.y + (staff ? 16 : 12);
        final mid = (top + bottom) / 2;
        final pen = Paint()
          ..color = _black
          ..strokeWidth = 1.1
          ..style = PaintingStyle.stroke;
        final brace = Path()
          ..moveTo(4, top)
          ..quadraticBezierTo(-2, top + 2, 0, (top + mid) / 2)
          ..quadraticBezierTo(2, mid - 4, -4, mid)
          ..quadraticBezierTo(2, mid + 4, 0, (bottom + mid) / 2)
          ..quadraticBezierTo(-2, bottom - 2, 4, bottom);
        canvas.drawPath(brace, pen);
        if (staff) {
          canvas.drawLine(Offset(6, top), Offset(6, bottom), pen);
          for (final note in line.notes.where((n) => n.glyph.barAfter)) {
            final x = note.bounds.right - 3;
            canvas.drawLine(
              Offset(x, line.y + 16),
              Offset(x, offset + lower.y - 16),
              pen,
            );
          }
        }
        canvas.translate(0, offset);
        drawLine(lower);
      }
      canvas.restore();
      canvas.restore();
    }
    if (pages.length > 1 && visible.bottom >= h - margin) {
      _text(
        canvas,
        '${page.index + 1} / ${pages.length}',
        Rect.fromLTWH(margin, h - math.max(29, margin * .75), inner, 20),
        12,
        color: _gray,
        align: TextAlign.center,
      );
    }
  }
}
