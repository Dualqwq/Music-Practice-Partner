import 'dart:math' as math;
import 'dart:typed_data';
import 'music.dart';

class Partial {
  const Partial(this.number, this.hz, this.dbfs);
  final int number;
  final double hz;
  final double dbfs;
}

class Reading {
  Reading(this.hz, this.confidence, this.partials, [this.a4 = 440]);
  final double a4;
  final double hz, confidence;
  final List<Partial> partials;
  int get nearest => midiOf(hz, a4).round();
  double get cents => (midiOf(hz, a4) - nearest) * 100;
  double get deltaHz => hz - frequency(nearest, a4);
}

class PitchMeter {
  static const int sampleRate = 24000, frameSize = 2048;
  final _differences = Float64List(444);
  final _weighted = Float64List(frameSize);
  final _window = Float64List.fromList(
    List.generate(
      frameSize,
      (i) => .5 - .5 * math.cos(2 * math.pi * i / (frameSize - 1)),
    ),
  );
  double levelDb = -100;

  double _period(int lag) {
    final a = _differences[lag - 1],
        b = _differences[lag],
        c = _differences[lag + 1];
    final curvature = a + c - 2 * b;
    return lag +
        (curvature > 1e-10 ? (.5 * (a - c) / curvature).clamp(-.5, .5) : 0.0);
  }

  double _amplitude(double hz) {
    final coeff = 2 * math.cos(2 * math.pi * hz / sampleRate);
    var s1 = 0.0, s2 = 0.0;
    for (final x in _weighted) {
      final next = x + coeff * s1 - s2;
      s2 = s1;
      s1 = next;
    }
    return 4 *
        math.sqrt(math.max(0, s1 * s1 + s2 * s2 - coeff * s1 * s2)) /
        (frameSize - 1);
  }

  Reading? analyze(Float32List samples, int overtones, {double a4 = 440}) {
    if (samples.length != frameSize) return null;
    var mean = 0.0, energy = 0.0;
    for (final x in samples) {
      mean += x;
      energy += x * x;
    }
    mean /= frameSize;
    final rms = math.sqrt(math.max(0, energy / frameSize - mean * mean));
    levelDb = 20 * math.log(math.max(rms, .00001)) / math.ln10;
    if (rms < .0025) return null;
    for (var i = 0; i < frameSize; i++) {
      _weighted[i] = (samples[i] - mean) * _window[i];
    }
    // YIN cumulative mean normalized difference, followed by parabolic interpolation.
    const minLag = 9, maxLag = 440, span = 1024;
    var sum = 0.0, best = minLag, found = false, limit = maxLag + 1;
    for (var lag = 1; lag <= limit; lag++) {
      var difference = 0.0;
      for (var i = 0; i < span; i++) {
        final diff = samples[i + lag] - samples[i];
        difference += diff * diff;
      }
      sum += difference;
      final v = _differences[lag] = sum < 1e-12 ? 1 : difference * lag / sum;
      if (lag <= minLag || found) continue;
      final prev = _differences[lag - 1];
      if (prev < .14 && prev <= v && prev <= _differences[lag - 2]) {
        best = lag - 1;
        found = true;
        limit = math.min(maxLag + 1, 3 * best + 6);
      } else if (prev < _differences[best]) {
        best = lag - 1;
      }
    }
    if (!found && _differences[best] > .22) return null;
    // A bowed string can be dominated by H2 or H3. A longer period must both
    // explain more of the waveform and have a partial outside the shorter period's grid.
    final initial = _period(best);
    if (found) {
      // At high pitches the first usable minimum can be two periods of H3.
      for (final (numerator, denominator) in const [(3, 2), (2, 1), (3, 1)]) {
        final target = (initial * numerator / denominator).round();
        if (target > maxLag) break;
        var candidate = target;
        for (var lag = target - 2; lag <= math.min(target + 2, maxLag); lag++) {
          if (_differences[lag] < _differences[candidate]) candidate = lag;
        }
        final before = _differences[best], after = _differences[candidate];
        if (after >= .58 * before || before - after < .01) continue;
        final fundamental = sampleRate / _period(candidate);
        for (var k = 1; k <= 5 && k * fundamental < sampleRate / 2; k++) {
          if (k % numerator != 0 && _amplitude(k * fundamental) > rms * .12) {
            best = candidate;
            break;
          }
        }
      }
    }
    var hz = sampleRate / _period(best);
    // Refine using the phase advance of two Hann-windowed measurements. This also
    // corrects the small high-note bias of a parabola fit on integer lag samples.
    const half = frameSize ~/ 2;
    var re1 = 0.0, im1 = 0.0, re2 = 0.0, im2 = 0.0;
    final omega = 2 * math.pi * hz / sampleRate;
    for (var i = 0; i < half; i++) {
      final w = _window[i * 2],
          co = math.cos(omega * i) * w,
          si = -math.sin(omega * i) * w;
      re1 += co * (samples[i] - mean);
      im1 += si * (samples[i] - mean);
      re2 += co * (samples[i + half] - mean);
      im2 += si * (samples[i + half] - mean);
    }
    if (math.min(
          math.sqrt(re1 * re1 + im1 * im1),
          math.sqrt(re2 * re2 + im2 * im2),
        ) >
        rms * half * .028) {
      final phase = math.atan2(im2 * re1 - re2 * im1, re2 * re1 + im2 * im1);
      final predicted = omega * half;
      final error = (phase - predicted + math.pi) % (2 * math.pi) - math.pi;
      final refined = hz + error * sampleRate / (2 * math.pi * half);
      if ((refined / hz - 1).abs() < .016) hz = refined;
    }
    final harmonics = <Partial>[];
    for (var n = 1; n <= overtones + 1 && n * hz < sampleRate / 2; n++) {
      final amplitude = _amplitude(n * hz);
      harmonics.add(
        Partial(
          n,
          n * hz,
          20 * math.log(math.max(1e-5, amplitude)) / math.ln10,
        ),
      );
    }
    return Reading(hz, 1 - _differences[best], harmonics, a4);
  }
}
