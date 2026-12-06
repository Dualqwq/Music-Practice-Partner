import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:archive/archive_io.dart';
import 'package:pdf/pdf.dart';
// The public raw-image factory retains the uncompressed RGB of every page.
// These two low-level PDF types allow lossless, already compressed gray strips.
// ignore: implementation_imports
import 'package:pdf/src/pdf/format/num.dart';
// ignore: implementation_imports
import 'package:pdf/src/pdf/obj/xobject.dart';
import '../ui/score_print_layout.dart';

class _PdfStrip extends PdfXObject implements PdfImage {
  _PdfStrip(PdfDocument doc, this.width, this.height, Uint8List gray)
    : super(doc, '/Image', isBinary: true) {
    params['/Width'] = PdfNum(width);
    params['/Height'] = PdfNum(height);
    params['/BitsPerComponent'] = const PdfNum(8);
    params['/ColorSpace'] = const PdfName('/DeviceGray');
    params['/Filter'] = const PdfName('/FlateDecode');
    buf.putBytes(zlib.encode(gray));
  }
  @override
  final int width;
  @override
  final int height;
  @override
  String get name => '/I$objser';
  @override
  PdfImageOrientation get orientation => PdfImageOrientation.topLeft;
}

Uint8List _uint32(int value) =>
    (ByteData(4)..setUint32(0, value)).buffer.asUint8List();

void _pngChunk(IOSink file, String tag, List<int> payload) {
  final type = ascii.encode(tag);
  file
    ..add(_uint32(payload.length))
    ..add(type)
    ..add(payload)
    ..add(_uint32(getCrc32(payload, getCrc32(type))));
}

class _PngChunks implements Sink<List<int>> {
  _PngChunks(this.file);
  final IOSink file;
  @override
  void add(List<int> bytes) => _pngChunk(file, 'IDAT', bytes);
  @override
  void close() => _pngChunk(file, 'IEND', const []);
}

class PrintCancelled implements Exception {
  const PrintCancelled();
}

Future<Uint8List> _renderStrip(
  ScorePrintPlan plan,
  ScorePrintPage page,
  int pixels,
  int top,
  int height,
) async {
  final recorder = ui.PictureRecorder(), scale = pixels / page.size.width;
  final c = ui.Canvas(recorder);
  c.translate(0, -top.toDouble());
  c.scale(scale);
  final clip = ui.Rect.fromLTWH(
    0,
    top / scale,
    page.size.width,
    height / scale,
  );
  c.clipRect(clip);
  plan.paint(c, page, clip);
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(pixels, height);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) throw const FormatException('无法读取乐谱图像');
      final rgba = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final gray = Uint8List(pixels * height);
      for (var i = 0; i < gray.length; i++) {
        gray[i] = rgba[i * 4];
      }
      return gray;
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

/// [directory] is an empty, caller-owned temporary directory. Only return the
/// finished file after its streams close. Never allocate a whole long bitmap.
Future<File> writeScorePrint(
  ScorePrintPlan plan,
  Directory directory, {
  void Function(double progress)? onProgress,
  bool Function()? cancelled,
}) async {
  final options = plan.options;
  final output = File('${directory.path}/score.${options.extension}');
  final pdf = options.format == PrintFormat.pdf ? PdfDocument() : null;
  if (pdf != null) {
    PdfInfo(pdf, title: plan.source.title, producer: 'Music Practice Partner');
  }
  final zip = options.extension == 'zip'
      ? (ZipFileEncoder()..create(output.path, level: ZipFileEncoder.store))
      : null;
  final pixels = options.pixels;
  int pixelHeight(ScorePrintPage p) =>
      (p.size.height * pixels / p.size.width).ceil();
  final total = plan.pages.fold(0, (sum, p) => sum + pixelHeight(p));
  var done = 0;
  void check() {
    if (cancelled?.call() == true) throw const PrintCancelled();
  }

  try {
    for (final page in plan.pages) {
      check();
      final height = pixelHeight(page);
      final pointsH = options.widthPoints * page.size.height / page.size.width;
      final userUnit = math.max(1, (pointsH / 14400).ceil());
      final w = options.widthPoints / userUnit, h = pointsH / userUnit;
      PdfGraphics? graphics;
      final name =
          '${(page.index + 1).toString().padLeft(math.max(3, plan.pages.length.toString().length), '0')}.png';
      final png = zip == null ? output : File('${directory.path}/$name');
      IOSink? sink;
      Sink<List<int>>? compressed;
      if (pdf != null) {
        final pdfPage = PdfPage(pdf, pageFormat: PdfPageFormat(w, h));
        if (userUnit > 1) {
          pdf.catalog.params['/Version'] = const PdfName('/1.7');
          pdfPage.params['/UserUnit'] = PdfNum(userUnit);
        }
        graphics = pdfPage.getGraphics();
      } else {
        sink = png.openWrite()..add(const [137, 80, 78, 71, 13, 10, 26, 10]);
        _pngChunk(sink, 'IHDR', [
          ..._uint32(pixels),
          ..._uint32(height),
          8,
          0,
          0,
          0,
          0,
        ]);
        compressed = zlib.encoder.startChunkedConversion(_PngChunks(sink));
      }
      try {
        for (var y = 0; y < height; y += 512) {
          check();
          final rows = math.min(512, height - y);
          final gray = await _renderStrip(plan, page, pixels, y, rows);
          if (pdf != null) {
            graphics!.drawImage(
              _PdfStrip(pdf, pixels, rows, gray),
              0,
              h * (height - y - rows) / height,
              w,
              h * rows / height,
            );
          } else {
            final scanlines = Uint8List(rows * (pixels + 1));
            for (var r = 0; r < rows; r++) {
              final start = r * (pixels + 1) + 1;
              scanlines.setRange(start, start + pixels, gray, r * pixels);
            }
            compressed!.add(scanlines);
            await sink!.flush();
          }
          done += rows;
          onProgress?.call(done / total);
        }
      } finally {
        if (sink != null) {
          try {
            compressed?.close();
          } finally {
            await sink.close();
          }
        }
      }
      if (zip != null) {
        await zip.addFile(png, name, ZipFileEncoder.store);
        await png.delete();
      }
    }
    check();
    if (pdf != null) {
      await output.writeAsBytes(
        await pdf.save(enableEventLoopBalancing: true),
        flush: true,
      );
    }
  } finally {
    await zip?.close();
  }
  return output;
}
