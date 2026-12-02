import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyin/audio/music.dart';
import 'package:xianyin/audio/piano.dart';

const _rate = 32000;

// Measure the spectrum of the rendered samples independently of the sampler.
({double amplitude, double phase}) _partial(
  Int16List pcm,
  double hz,
  double start,
  double seconds,
) {
  final offset = (start * _rate).round(), length = (seconds * _rate).round();
  var real = 0.0, imaginary = 0.0;
  for (var i = 0; i < length; i++) {
    final window = .5 - .5 * math.cos(2 * math.pi * i / (length - 1));
    final value = pcm[offset + i] / 32768 * window;
    final phase = 2 * math.pi * hz * (offset + i) / _rate;
    real += value * math.cos(phase);
    imaginary -= value * math.sin(phase);
  }
  return (
    amplitude: 4 * math.sqrt(real * real + imaginary * imaginary) / length,
    phase: math.atan2(imaginary, real),
  );
}

double _rms(Int16List data, double start, double duration) {
  final first = (start * _rate).round(), count = (duration * _rate).round();
  var energy = 0.0;
  for (var i = first; i < first + count; i++) {
    energy += math.pow(data[i] / 32768, 2);
  }
  return math.sqrt(energy / count);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('钢琴键的基频随 A4 精确移动，黑键及两端音区均可取样', () async {
    for (final (midi, a4) in [
      for (final reference in [400.0, 440.0, 480.0])
        for (var key = 24; key <= 107; key++) (key, reference),
      (66, 432.0),
      (69, 442.3),
    ]) {
      final wave = await renderPianoKey(midi, 1.3, a4: a4);
      expect(ByteData.sublistView(wave).getUint32(24, Endian.little), _rate);
      final pcm = Int16List.sublistView(wave, 44), target = frequency(midi, a4);
      final early = _partial(pcm, target, .20, .43);
      final late = _partial(pcm, target, .69, .43);
      expect(early.amplitude, greaterThan(.004), reason: 'MIDI $midi');
      expect(late.amplitude, greaterThan(.003));
      final difference = late.phase - early.phase;
      final drift =
          math.atan2(math.sin(difference), math.cos(difference)) /
          (2 * math.pi * .49);
      final cents = 1200 * math.log((target + drift) / target) / math.ln2;
      expect(cents.abs(), lessThan(1.0), reason: 'MIDI $midi, A4=$a4');
    }
  });
  test('钢琴音含泛音和衰减，最短与最长时长都正确收音', () async {
    for (final seconds in [.5, 5.0]) {
      final piano = await renderPianoKey(69, seconds);
      final pcm = Int16List.sublistView(piano, 44);
      expect(pcm.length, (_rate * seconds).round());
      expect(pcm.first, 0);
      expect(pcm.last, 0);
      final fundamental = _partial(pcm, 440, .12, .18).amplitude;
      final overtones = [
        2,
        3,
        4,
      ].map((h) => _partial(pcm, 440.0 * h, .12, .18).amplitude);
      expect(overtones.reduce(math.max), greaterThan(.12 * fundamental));
      final sustain = _rms(pcm, seconds - .18, .07);
      expect(sustain, greaterThan(.001));
      expect(_rms(pcm, seconds - .005, .005), lessThan(sustain * .05));
      if (seconds == 5) expect(_rms(pcm, .04, .12), greaterThan(2 * sustain));
    }
  });
}
