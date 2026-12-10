/// 会话事件的批量落盘队列（app-channel-client.md §3）。
///
/// 渲染与 credit 不等它；这里仅兑现“事务成功后才能确认”的承诺。
/// Note: 取舍见 .agents/notes/implemented/2026-12-10-mobile-persistence-batching.md。
library;

import 'dart:async';

import 'sync_client.dart' show ItemPersister, SessionEvent;

/// 一条客户端写链。按会话分事务，同批内保留事件到达顺序。
class EventPersistence {
  EventPersistence({
    required ItemPersister persister,
    required void Function() Function(void Function() fn, int ms) schedule,
    required void Function(String sid, int seq) committed,
    required void Function(Object error) failed,
  }) : _persister = persister,
       _schedule = schedule,
       _committed = committed,
       _failed = failed;

  /// 既有持久化契约的批次大小与首条等待时间，不是新的限流策略。
  static const batchSize = 64;
  static const flushMs = 200;

  final ItemPersister _persister;
  final void Function() Function(void Function() fn, int ms) _schedule;
  final void Function(String sid, int seq) _committed;
  final void Function(Object error) _failed;
  final Map<String, _PendingEvents> _pending = {};
  final Set<String> _failedSessions = {};
  Future<void> _chain = Future<void>.value();
  void Function()? _cancelFlush;
  int _count = 0;

  /// 入队。已失败的会话本轮不再确认，等下一条连接从原水位重放。
  void add(String sid, SessionEvent event, int seq) {
    if (_failedSessions.contains(sid)) return;
    final batch = _pending.putIfAbsent(sid, () => _PendingEvents(sid, seq));
    batch.events.add(event);
    if (seq > batch.seq) batch.seq = seq;
    _count += 1;
    if (_count >= batchSize) {
      flush();
    } else {
      _cancelFlush ??= _schedule(flush, flushMs);
    }
  }

  /// 把尾批接到写链上；同步摘走队列，后续到达不会改变在途事务。
  void flush() {
    _cancelFlush?.call();
    _cancelFlush = null;
    if (_pending.isEmpty) return;
    final batches = _pending.values.toList(growable: false);
    _pending.clear();
    _count = 0;
    _chain = _chain.then((_) async {
      for (final batch in batches) {
        // 前一批失败时，已经接到链尾的同会话批次也不能跨过它。
        if (_failedSessions.contains(batch.sid)) continue;
        try {
          await _persister.persist(
            sid: batch.sid,
            events: batch.events,
            seq: batch.seq,
          );
        } catch (error) {
          _failedSessions.add(batch.sid);
          _failed(error);
          continue;
        }
        _committed(batch.sid, batch.seq);
      }
    });
  }

  /// 收尾等待已经接手的事件落盘；失败仍由诊断回调如实报告。
  Future<void> drain() {
    flush();
    return _chain;
  }

  /// 新连接必须先收完旧写链，才允许从未确认水位重放失败的会话。
  Future<void> beginRun() async {
    await drain();
    _failedSessions.clear();
  }
}

class _PendingEvents {
  _PendingEvents(this.sid, this.seq);

  final String sid;
  int seq;
  final List<SessionEvent> events = [];
}
