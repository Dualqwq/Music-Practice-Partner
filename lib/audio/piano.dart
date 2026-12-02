import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'music.dart';

/// The recordings are rooted at C1, E-flat1, F-sharp1, A1, …, C8.
Future<Uint8List> renderPianoKey(
  int midi,
  double seconds, {
  double a4 = 440,
}) async {
  RangeError.checkValueInInterval(midi, 24, 107, 'midi');
  if (!seconds.isFinite || seconds <= 0 || seconds > 5) {
    throw RangeError.value(seconds, 'seconds');
  }
  if (!a4.isFinite || a4 < 400 || a4 > 480) {
    throw RangeError.value(a4, 'a4');
  }
  const rate = 32000;
  final root = (midi / 3).round() * 3;
  final recording = await rootBundle.load('assets/piano/$root.pcm');
  final pcm = Int16List.sublistView(recording);
  final step = frequency(midi, a4) / frequency(root);
  final frames = (seconds * rate).round();
  if ((frames * step).floor() + 2 >= pcm.length) {
    throw const FormatException('钢琴采样不完整');
  }
  final wave = pcm16Wave(frames, rate);
  final output = Int16List.sublistView(wave, 44);
  final release = math.min(frames, (rate * .085).round());
  for (var i = 0; i < frames; i++) {
    final at = i * step, j = at.floor(), f = at - j;
    final a = pcm[j == 0 ? 0 : j - 1],
        b = pcm[j],
        c = pcm[j + 1],
        d = pcm[j + 2];
    // Cubic Hermite interpolation preserves the attack between sampled keys.
    final slope = .5 * (c - a), nextSlope = .5 * (d - b);
    final delta = c - b;
    final quadratic = 3 * delta - 2 * slope - nextSlope;
    final cubic = slope + nextSlope - 2 * delta;
    var value = b + f * (slope + f * (quadratic + f * cubic));
    if (i >= frames - release) {
      final t = (frames - 1 - i) / math.max(1, release - 1);
      value *= t * t * (3 - 2 * t);
    }
    output[i] = value.round().clamp(-32768, 32767);
  }
  return wave;
}
