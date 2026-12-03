import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'pitch.dart';
import 'capture_frames.dart';

typedef PitchFrame = ({Float32List samples, int partials, double a4});
typedef _Launch = ({SendPort reply, int? session, int partials, double a4});

/// A long-lived analyzer. During overload only the latest waiting window matters.
class LivePitch {
  LivePitch(this.onReading);
  final void Function(Reading?) onReading;
  final _port = ReceivePort();
  SendPort? _worker;
  Isolate? _isolate;
  PitchFrame? _next;
  bool _busy = false, _closed = false;
  bool _native = false;
  ({int partials, double a4})? _config;

  Future<void> start({int? session, int partials = 5, double a4 = 440}) async {
    _native = session != null;
    _port.listen((result) {
      if (_closed) return;
      if (result is SendPort) {
        _worker = result;
        if (_config != null) _worker!.send(_config);
      } else {
        _busy = false;
        onReading(result as Reading?);
      }
      _dispatch();
    });
    final isolate = await Isolate.spawn(_analyze, (
      reply: _port.sendPort,
      session: session,
      partials: partials,
      a4: a4,
    ));
    if (_closed) {
      if (!_native) isolate.kill(priority: Isolate.immediate);
    } else {
      _isolate = isolate;
    }
  }

  void configure(int partials, double a4) {
    _config = (partials: partials, a4: a4);
    if (_native && !_closed) _worker?.send(_config);
  }

  void submit(Float32List samples, int partials, double a4) {
    if (_closed) return;
    // The microphone reuses its native buffer on the next poll.
    _next = (
      samples: Float32List.fromList(samples),
      partials: partials,
      a4: a4,
    );
    _dispatch();
  }

  void _dispatch() {
    final frame = _next;
    if (_busy || frame == null || _worker == null) return;
    _busy = true;
    _next = null;
    _worker!.send(frame);
  }

  static Future<void> _analyze(_Launch start) async {
    final reply = start.reply;
    final input = ReceivePort(), meter = PitchMeter();
    var running = true, partials = start.partials, a4 = start.a4;
    reply.send(input.sendPort);
    input.listen((message) {
      if (message is PitchFrame) {
        reply.send(
          meter.analyze(message.samples, message.partials, a4: message.a4),
        );
      } else if (message is ({int partials, double a4})) {
        partials = message.partials;
        a4 = message.a4;
      } else {
        running = false;
        input.close();
      }
    });
    if (start.session case final session?) {
      final frames = CaptureFrames(session);
      try {
        while (running) {
          final count = frames.wait();
          if (count < 0) break;
          if (count > 0) {
            reply.send(meter.analyze(frames.samples, partials, a4: a4));
          }
          // Yield for configuration and stop messages between sample-clock hops.
          await Future<void>.delayed(Duration.zero);
        }
      } finally {
        frames.close();
        input.close();
      }
    }
  }

  void close() {
    _closed = true;
    _port.close();
    if (_native) {
      _worker?.send(false);
    } else {
      _isolate?.kill(priority: Isolate.immediate);
    }
    _next = null;
  }
}
