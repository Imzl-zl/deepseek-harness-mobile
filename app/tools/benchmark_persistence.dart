/// 本地真实 SQLite 持久化对照：逐条提交 vs 生产批量写链。
/// 跑法：flutter test --no-pub --timeout 60s tools/benchmark_persistence.dart
/// 不计建库、重开、查询；不含网络、解箱、渲染或 200 ms 等待时间。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dsh_mobile/core/event_persistence.dart';
import 'package:dsh_mobile/core/sync_client.dart';
import 'package:dsh_mobile/data/host_scope.dart';
import 'package:dsh_mobile/data/scoped_store.dart';
import 'package:dsh_mobile/data/store.dart';
import 'package:dsh_mobile/platform/sqflite_item_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

typedef Sample = ({
  double ms,
  int commits,
  int cursor,
  List<List<Object?>> rows,
});

List<SessionEvent> inputOf({required bool updates}) => [
  for (var i = 0; i < 256; ++i)
    SessionEvent(
      itemId: updates ? 't:${i ~/ 2}' : 'm:$i',
      type: updates
          ? (i.isEven ? 'tool/call' : 'tool/result')
          : 'assistant/message',
      seq: i + 1,
      time: i + 1,
      data: updates
          ? (i.isEven
                ? {
                    'callId': 'c${i ~/ 2}',
                    'name': 'read',
                    'arguments': '{"path":"a.dart"}',
                  }
                : {
                    'message': {
                      'id': 'r$i',
                      'role': 'tool',
                      'toolCallId': 'c${i ~/ 2}',
                      'content': [
                        {'type': 'text', 'text': '文件正文 $i'},
                      ],
                    },
                  })
          : {
              'message': {
                'id': 'm$i',
                'role': 'assistant',
                'content': [
                  {'type': 'text', 'text': '第 $i 条数据。${'相同输入、完整内容。' * 20}'},
                ],
              },
            },
    ),
];

double median(List<double> values) {
  final sorted = [...values]..sort();
  return sorted[sorted.length ~/ 2];
}

void main() {
  late String tempRoot;
  late String scratch;
  var databaseId = 0;
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempRoot = await Directory.systemTemp.resolveSymbolicLinks();
    final dir = await Directory(tempRoot).createTemp('dsh_persistence_bench_');
    scratch = await dir.resolveSymbolicLinks();
  });
  tearDownAll(() async {
    final resolved = await Directory(scratch).resolveSymbolicLinks();
    stdout.writeln('清理本次基准临时目录：$resolved');
    if (!path.equals(resolved, scratch) ||
        !path.equals(path.dirname(resolved), tempRoot) ||
        !path.basename(resolved).startsWith('dsh_persistence_bench_')) {
      throw StateError('基准临时目录不符：$resolved');
    }
    await Directory(resolved).delete(recursive: true);
  });

  Future<Sample> sample(List<SessionEvent> input, bool batched) async {
    final db = SqfliteItemStore(
      directory: scratch,
      fileName: 'sample_${++databaseId}.db',
    );
    await db.open();
    final store = ScopedItemStore(db, const HostScope('benchmark'));
    final persister = StoreItemPersister(store);
    var commits = 0;
    try {
      final watch = Stopwatch()..start();
      if (batched) {
        final writer = EventPersistence(
          persister: persister,
          // 阈值/排空由生产队列处理；不把固定等待混入写入耗时。
          schedule: (_, _) => () {},
          committed: (_, _) => commits += 1,
          failed: (error) => fail('真实 SQLite 提交失败：$error'),
        );
        for (final event in input) {
          writer.add('s', event, event.seq);
        }
        await writer.drain();
      } else {
        for (final event in input) {
          await persister.persist(sid: 's', events: [event], seq: event.seq);
          commits += 1;
        }
      }
      watch.stop();
      await db.close();
      await db.open();
      final rows = <List<Object?>>[
        for (final row in await store.itemsOf('s'))
          [row.itemId, row.seq, row.kind, row.toEvent().data],
      ];
      final cursor = await store.cursorOf('s');
      expect(cursor, input.last.seq);
      return (
        ms: watch.elapsedMicroseconds / 1000,
        commits: commits,
        cursor: cursor,
        rows: rows,
      );
    } finally {
      await db.close();
    }
  }

  for (final updates in [false, true]) {
    test(updates ? '同一工具的调用和结果：逐条 vs 批量' : '独立消息：逐条 vs 批量', () async {
      final input = inputOf(updates: updates);
      await sample(input.sublist(0, 16), false);
      await sample(input.sublist(0, 16), true);
      final times = <bool, List<double>>{false: [], true: []};
      List<List<Object?>>? oracle;
      for (var round = 0; round < 5; ++round) {
        for (final batched in round.isEven ? [false, true] : [true, false]) {
          final result = await sample(input, batched);
          oracle ??= result.rows;
          expect(result.rows, oracle, reason: '两条生产路径重开库后必须逐字段一致');
          expect(result.rows, hasLength(updates ? 128 : 256));
          expect(
            result.commits,
            batched
                ? (input.length / EventPersistence.batchSize).ceil()
                : input.length,
          );
          if (updates) {
            for (final row in result.rows) {
              final payload = row.last! as Map;
              expect(payload['name'], 'read');
              expect(payload['arguments'], '{"path":"a.dart"}');
              expect(payload['message'], isNotNull);
            }
          }
          times[batched]!.add(result.ms);
        }
      }
      final before = median(times[false]!);
      final after = median(times[true]!);
      stdout.writeln(
        jsonEncode({
          'scenario': updates ? 'tool-call-result' : 'independent-messages',
          'events': input.length,
          'rounds': 5,
          'commits_before': input.length,
          'commits_after': math.max(
            1,
            (input.length / EventPersistence.batchSize).ceil(),
          ),
          'single_ms': times[false],
          'batched_ms': times[true],
          'median_single_ms': before,
          'median_batched_ms': after,
          'speedup': before / after,
          'reopened_contents_equal': true,
        }),
      );
    });
  }
}
