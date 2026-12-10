/// 只量累加器：JSON 解码 + 每个可显示 delta 的完整双段快照，不含网络或 Flutter。
/// 历史实现保留本次修改前的 accept/message 逻辑，作为逐帧差分 oracle。
/// 运行：dart tools/benchmark_live_message.dart（无依赖安装）。
library;

import 'dart:convert';
import 'dart:io' show stdout;

import 'package:dsh_mobile/core/live_message.dart';

typedef _Frame = ({int stream, int rev, String payload});
typedef _Accept =
    bool Function({
      required int stream,
      required int rev,
      required String payload,
    });
typedef _Probe = ({_Accept accept, LiveMessage Function() snapshot});
typedef _Factory = _Probe Function();

// 修改前的产品实现；只存在于这个本地基准，不进入生产路径。
class _BeforeAssembler {
  int? _stream;
  int? _lastRev;
  final StringBuffer _reasoning = StringBuffer();
  final StringBuffer _text = StringBuffer();

  LiveMessage get message =>
      LiveMessage(reasoning: _reasoning.toString(), text: _text.toString());

  bool accept({
    required int stream,
    required int rev,
    required String payload,
  }) {
    if (_stream != stream) {
      _stream = stream;
      _lastRev = null;
      _reasoning.clear();
      _text.clear();
    }
    final last = _lastRev;
    _lastRev = rev;
    if (last != null && rev != last + 1) {
      _reasoning.clear();
      _text.clear();
      return false;
    }
    final chunk = _chunkOf(payload);
    final type = chunk['type'];
    final text = chunk['text'];
    if (text is! String || text.isEmpty) return false;
    switch (type) {
      case 'text-delta':
        _text.write(text);
        return true;
      case 'reasoning-delta':
        _reasoning.write(text);
        return true;
      default:
        return false;
    }
  }

  static Map<Object?, Object?> _chunkOf(String payload) {
    try {
      final parsed = jsonDecode(payload);
      if (parsed is Map) {
        final chunk = parsed['chunk'];
        if (chunk is Map) return chunk;
      }
    } catch (_) {
      // 同旧产品逻辑：载荷读不懂只停在当前内容。
    }
    return const <Object?, Object?>{};
  }
}

_Probe _before() {
  final acc = _BeforeAssembler();
  return (accept: acc.accept, snapshot: () => acc.message);
}

_Probe _after() {
  final acc = LiveMessageAssembler();
  return (accept: acc.accept, snapshot: () => acc.message);
}

_Frame _delta(int rev, String type, String text, {int stream = 1}) => (
  stream: stream,
  rev: rev,
  payload: jsonEncode({
    'type': 'chunk',
    'time': 1,
    'chunk': {'type': type, 'index': 0, 'text': text},
  }),
);

List<_Frame> _reasoningThenText() {
  final reasoning = 'r' * 1024;
  final text = 't' * 32;
  return [
    for (var i = 0; i < 128; i++) _delta(i, 'reasoning-delta', reasoning),
    for (var i = 0; i < 1000; i++) _delta(128 + i, 'text-delta', text),
  ];
}

List<_Frame> _alternating() => [
  for (var i = 0; i < 1000; i++)
    _delta(i, i.isEven ? 'reasoning-delta' : 'text-delta', 'x' * 128),
];

List<_Frame> _boundaries() => [
  _delta(0, 'reasoning-delta', '先想'),
  _delta(1, 'reasoning-delta', '再想'),
  _delta(2, 'text-delta', '正文'),
  _delta(3, 'text-delta', '继续'),
  (stream: 1, rev: 4, payload: '{'),
  _delta(5, 'tool-call-delta', '不显示'),
  _delta(9, 'reasoning-delta', '跳号丢弃'),
  _delta(10, 'text-delta', '连续接收'),
  (stream: 2, rev: 0, payload: jsonEncode({'type': 'start'})),
  _delta(1, 'reasoning-delta', '新流', stream: 2),
  _delta(2, 'text-delta', '新文', stream: 2),
];

/// 在计时之外逐帧深比较，避免把相同字符串比较的开销算进快照耗时。
Map<String, int> _validate(List<_Frame> frames) {
  final before = _before();
  final after = _after();
  LiveMessage? previousBefore;
  LiveMessage? previousAfter;
  var repeatedBefore = 0;
  var repeatedAfter = 0;
  var repeatedReasoningBefore = 0;
  var repeatedReasoningAfter = 0;
  for (final frame in frames) {
    final acceptedBefore = before.accept(
      stream: frame.stream,
      rev: frame.rev,
      payload: frame.payload,
    );
    final acceptedAfter = after.accept(
      stream: frame.stream,
      rev: frame.rev,
      payload: frame.payload,
    );
    final old = before.snapshot();
    final next = after.snapshot();
    if (acceptedBefore != acceptedAfter || old != next) {
      throw StateError('双段快照不等价：stream=${frame.stream} rev=${frame.rev}');
    }
    final oldPrevious = previousBefore;
    if (oldPrevious != null) {
      if (old.reasoning == oldPrevious.reasoning &&
          !identical(old.reasoning, oldPrevious.reasoning)) {
        repeatedBefore += old.reasoning.length;
        repeatedReasoningBefore += 1;
      }
      if (old.text == oldPrevious.text &&
          !identical(old.text, oldPrevious.text)) {
        repeatedBefore += old.text.length;
      }
    }
    final nextPrevious = previousAfter;
    if (nextPrevious != null) {
      if (next.reasoning == nextPrevious.reasoning &&
          !identical(next.reasoning, nextPrevious.reasoning)) {
        repeatedAfter += next.reasoning.length;
        repeatedReasoningAfter += 1;
      }
      if (next.text == nextPrevious.text &&
          !identical(next.text, nextPrevious.text)) {
        repeatedAfter += next.text.length;
      }
    }
    previousBefore = old;
    previousAfter = next;
  }
  return {
    'equivalentSnapshots': frames.length,
    // 不变文本却换了实例时的字符长度累计；不是驻留内存或 heap 分配采样。
    'repeatedSnapshotCodeUnitsBefore': repeatedBefore,
    'repeatedSnapshotCodeUnitsAfter': repeatedAfter,
    'unchangedReasoningNewInstancesBefore': repeatedReasoningBefore,
    'unchangedReasoningNewInstancesAfter': repeatedReasoningAfter,
  };
}

({int micros, int checksum}) _run(_Factory create, List<_Frame> frames) {
  final acc = create();
  var checksum = 0;
  final watch = Stopwatch()..start();
  for (final frame in frames) {
    if (!acc.accept(
      stream: frame.stream,
      rev: frame.rev,
      payload: frame.payload,
    )) {
      continue;
    }
    final message = acc.snapshot();
    checksum += message.reasoning.length * 31 + message.text.length;
    if (message.reasoning.isNotEmpty) {
      checksum ^= message.reasoning.codeUnitAt(message.reasoning.length - 1);
    }
    if (message.text.isNotEmpty) {
      checksum ^= message.text.codeUnitAt(message.text.length - 1);
    }
  }
  watch.stop();
  return (micros: watch.elapsedMicroseconds, checksum: checksum);
}

void _benchmark(String name, List<_Frame> frames) {
  final work = _validate(frames);
  for (var i = 0; i < 2; i++) {
    _run(_before, frames);
    _run(_after, frames);
  }
  final before = <int>[];
  final after = <int>[];
  for (var i = 0; i < 5; i++) {
    final old = i.isEven ? _run(_before, frames) : null;
    final next = _run(_after, frames);
    final oldResult = old ?? _run(_before, frames);
    if (oldResult.checksum != next.checksum) {
      throw StateError('计时路径的输出校验和不一致：$name');
    }
    before.add(oldResult.micros);
    after.add(next.micros);
  }
  before.sort();
  after.sort();
  stdout.writeln(
    jsonEncode({
      'workload': name,
      'frames': frames.length,
      'warmupsPerPath': 2,
      'samplesPerPath': 5,
      'beforeMedianMs': before[2] / 1000,
      'afterMedianMs': after[2] / 1000,
      ...work,
    }),
  );
}

void main() {
  final total = Stopwatch()..start();
  _benchmark('128Ki reasoning then 1000 text deltas', _reasoningThenText());
  _benchmark('1000 alternating reasoning/text deltas', _alternating());
  stdout.writeln(jsonEncode({'boundaryReplay': _validate(_boundaries())}));
  total.stop();
  if (total.elapsed >= const Duration(seconds: 20)) {
    throw StateError('本地基准超过 20s 预算：${total.elapsedMilliseconds}ms');
  }
  stdout.writeln(
    jsonEncode({
      'totalMs': total.elapsedMilliseconds,
      'scope':
          'Dart JIT accumulator only; no Flutter, socket or end-to-end claim',
    }),
  );
}
