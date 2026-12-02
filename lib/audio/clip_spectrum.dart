import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

const _bins = 88, _firstMidi = 21, _fftSize = 4096;

/// The input is the canonical mono PCM16 WAV written by xy_export_clip.
/// Return semitone-band energy, high pitches at the top and time left to right.
({Uint8List pixels, int columns, double seconds}) _measure(Uint8List wave) {
  final b = ByteData.sublistView(wave);
  if (wave.length < 46 ||
      b.getUint32(0) != 0x52494646 ||
      b.getUint32(8) != 0x57415645 ||
      b.getUint32(12) != 0x666d7420 ||
      b.getUint32(16, Endian.little) != 16 ||
      b.getUint16(20, Endian.little) != 1 ||
      b.getUint16(22, Endian.little) != 1 ||
      b.getUint16(34, Endian.little) != 16 ||
      b.getUint32(36) != 0x64617461) {
    throw const FormatException('无法读取片段的单声道 PCM 频谱');
  }
  final rate = b.getUint32(24, Endian.little),
      count = b.getUint32(40, Endian.little) ~/ 2;
  if (rate != 24000 ||
      count <= 0 ||
      count > rate * 20 + 1 ||
      44 + count * 2 > wave.length) {
    throw const FormatException('频谱片段的长度或采样率无效');
  }
  final cols = math.max(1, (count / (rate * .04)).ceil());
  final samples = Float64List.fromList(
    List.generate(count, (i) => b.getInt16(44 + 2 * i, Endian.little) / 32768),
  );
  final window = Float64List.fromList(
    List.generate(
      _fftSize,
      (i) => .5 - .5 * math.cos(2 * math.pi * i / (_fftSize - 1)),
    ),
  );
  final cosines = Float64List(_fftSize ~/ 2),
      sines = Float64List(_fftSize ~/ 2);
  for (var i = 0; i < cosines.length; i++) {
    final angle = -2 * math.pi * i / _fftSize;
    cosines[i] = math.cos(angle);
    sines[i] = math.sin(angle);
  }
  final reverse = Int32List(_fftSize);
  for (var k = 1; k < _fftSize; k++) {
    reverse[k] = (reverse[k >> 1] >> 1) | ((k & 1) * (_fftSize >> 1));
  }
  double fftBin(double midi) =>
      440 * math.pow(2, (midi - 69) / 12) * _fftSize / rate;
  final centers = List.generate(
    _bins,
    (i) => fftBin((_firstMidi + i).toDouble()),
  );
  final lower = List.generate(_bins, (i) => fftBin(_firstMidi + i - .5).ceil());
  final upper = List.generate(
    _bins,
    (i) => fftBin(_firstMidi + i + .5).floor(),
  );
  final re = Float64List(_fftSize), im = Float64List(_fftSize);
  final levels = Float32List(cols * _bins);
  var maxPower = 0.0;
  for (var column = 0; column < cols; column++) {
    final offset = ((column + .5) * count / cols).floor() - _fftSize ~/ 2;
    im.fillRange(0, im.length, 0);
    for (var i = 0; i < _fftSize; i++) {
      final j = offset + i;
      re[reverse[i]] = j < 0 || j >= count ? 0 : samples[j] * window[i];
    }
    // Radix-2 FFT, in-place on a Hann-windowed frame.
    for (var size = 2; size <= _fftSize; size *= 2) {
      final half = size ~/ 2, step = _fftSize ~/ size;
      for (var base = 0; base < _fftSize; base += size) {
        for (var k = 0; k < half; k++) {
          final a = base + k, c = a + half, angle = k * step;
          final x = re[c] * cosines[angle] - im[c] * sines[angle];
          final y = re[c] * sines[angle] + im[c] * cosines[angle];
          re[c] = re[a] - x;
          im[c] = im[a] - y;
          re[a] += x;
          im[a] += y;
        }
      }
    }
    double power(int k) => re[k] * re[k] + im[k] * im[k];
    for (var band = 0; band < _bins; band++) {
      final center = centers[band], k = center.floor(), fraction = center - k;
      var peak = power(k) * (1 - fraction) + power(k + 1) * fraction;
      for (var j = lower[band]; j <= upper[band]; j++) {
        peak = math.max(peak, power(j));
      }
      levels[(_bins - 1 - band) * cols + column] = peak;
      maxPower = math.max(maxPower, peak);
    }
  }
  final pixels = Uint8List(levels.length * 4);
  for (var i = 0; i < levels.length; i++) {
    final power = levels[i];
    final level = power <= 0 || maxPower == 0
        ? 0.0
        : ((10 * math.log(power / maxPower) / math.ln10 + 60) / 60).clamp(
            0.0,
            1.0,
          );
    final n = (level * 255).round();
    pixels[i * 4] = n;
    pixels[i * 4 + 1] = n;
    pixels[i * 4 + 2] = n;
    pixels[i * 4 + 3] = 255;
  }
  return (pixels: pixels, columns: cols, seconds: count / rate);
}

Future<Uint8List> clipSpectrumPng(Uint8List wave) async {
  final grid = await Isolate.run(() => _measure(wave));
  final buffer = await ui.ImmutableBuffer.fromUint8List(grid.pixels);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: grid.columns,
    height: _bins,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  try {
    final codec = await descriptor.instantiateCodec();
    final spectrum = (await codec.getNextFrame()).image;
    try {
      const width = 1000,
          height = 440,
          plot = ui.Rect.fromLTRB(100, 14, 979, 394);
      final recorder = ui.PictureRecorder(), ink = ui.Paint();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(const ui.Color(0xff151519), ui.BlendMode.src);
      canvas.drawImageRect(
        spectrum,
        ui.Rect.fromLTWH(0, 0, grid.columns.toDouble(), _bins.toDouble()),
        plot,
        ui.Paint()..filterQuality = ui.FilterQuality.low,
      );
      void label(String text, double x, double y) {
        final p =
            (ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: 13))
                  ..pushStyle(ui.TextStyle(color: const ui.Color(0xffeeeeee)))
                  ..addText(text))
                .build()
              ..layout(const ui.ParagraphConstraints(width: 120));
        canvas.drawParagraph(p, ui.Offset(x, y));
        p.dispose();
      }

      ink.color = const ui.Color(0x6082adbc);
      for (final midi in [24, 36, 48, 60, 69, 84, 96, 108]) {
        final y = plot.bottom - (midi - _firstMidi + .5) * plot.height / _bins;
        canvas.drawLine(ui.Offset(plot.left, y), ui.Offset(plot.right, y), ink);
        final hz = (440 * math.pow(2, (midi - 69) / 12)).round();
        label('$midi / $hz Hz', 3, y - 8);
      }
      for (var i = 0; i <= 5; i++) {
        final x = plot.left + plot.width * i / 5;
        canvas.drawLine(ui.Offset(x, plot.top), ui.Offset(x, plot.bottom), ink);
        label(
          '${(grid.seconds * i / 5).toStringAsFixed(2)}s',
          x - 17,
          plot.bottom + 5,
        );
      }
      label('MIDI / Hz', 4, plot.bottom + 6);
      final pic = recorder.endRecording();
      try {
        final img = await pic.toImage(width, height);
        try {
          final data = await img.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) throw const FormatException('频谱图生成失败');
          return data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
        } finally {
          img.dispose();
        }
      } finally {
        pic.dispose();
      }
    } finally {
      spectrum.dispose();
      codec.dispose();
    }
  } finally {
    descriptor.dispose();
    buffer.dispose();
  }
}
