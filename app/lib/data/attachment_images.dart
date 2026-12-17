/// 会话图片附件的内存缓存与按需拉取（`attachment.read`）。
///
/// 每台电脑一个 `AppModel`，所以缓存跟着它走，不跨主机串图。按 `attachmentId + profile`
/// 去重并发请求、保留最近使用的有限张数（总字节 ≤ 24 MiB），并在加载完成时通知界面。
///
/// Note: 为什么不落盘、为什么在电脑侧压到 `thumb` / `preview` —— 见
/// `.agents/notes/implemented/2026-12-17-image-and-html-preview.md`。
library;

import 'dart:collection';

import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../core/errors.dart' show ProtocolException;
import '../core/host_rpc.dart' show HostReads;
import '../model/image_attachment.dart';

class AttachmentImageCache extends ChangeNotifier {
  AttachmentImageCache(this._reads);

  final HostReads _reads;

  static const int _maxEntries = 64;
  static const int _maxTotalBytes = 24 * 1024 * 1024;

  final Map<String, AttachmentImage> _loaded = {};
  final Map<String, Future<AttachmentImage?>> _inflight = {};
  final Map<String, String> _errors = {};
  final LinkedHashSet<String> _lru = LinkedHashSet<String>();
  int _totalBytes = 0;
  bool _disposed = false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _inflight.clear();
    super.dispose();
  }

  static String _keyOf(ImageAttachmentRef ref, ImageProfile profile) =>
      '${ref.attachmentId}:${profile.wire}';

  /// 已加载好的图片（同步读，给首帧直接用，避免闪一次占位）。
  AttachmentImage? peek(ImageAttachmentRef ref, ImageProfile profile) {
    final image = _loaded[_keyOf(ref, profile)];
    if (image != null) {
      final key = _keyOf(ref, profile);
      _lru
        ..remove(key)
        ..add(key);
    }
    return image;
  }

  /// 上次加载失败的人话原因；`null` = 没失败（或还没加载）。
  String? errorOf(ImageAttachmentRef ref, ImageProfile profile) =>
      _errors[_keyOf(ref, profile)];

  /// 按需加载一张图；同一 `attachmentId + profile` 并发只发一次请求。
  Future<AttachmentImage?> load(
    ImageAttachmentRef ref,
    ImageProfile profile, {
    bool retry = false,
  }) {
    final key = _keyOf(ref, profile);
    if (!retry) {
      final cached = _loaded[key];
      if (cached != null) return Future.value(cached);
    } else {
      _errors.remove(key);
      _notify();
    }
    final existing = _inflight[key];
    if (existing != null) return existing;
    final future = _fetch(key, ref, profile);
    _inflight[key] = future;
    return future;
  }

  Future<AttachmentImage?> _fetch(
    String key,
    ImageAttachmentRef ref,
    ImageProfile profile,
  ) async {
    try {
      final image = await _reads.attachmentImage(
        attachment: ref,
        profile: profile,
      );
      if (image == null) {
        _errors[key] = '电脑侧返回的图片形状认不出';
        return null;
      }
      final previous = _loaded[key];
      if (previous != null) _totalBytes -= previous.bytes.length;
      _loaded[key] = image;
      _totalBytes += image.bytes.length;
      _lru
        ..remove(key)
        ..add(key);
      _evict();
      return image;
    } on ProtocolException catch (error) {
      _errors[key] = error.code.wire == 'connector/unsupported'
          ? '这台电脑的连接器版本较旧，不支持图片预览'
          : (error.message.isEmpty ? '图片读取失败' : error.message);
      return null;
    } on Object catch (error) {
      _errors[key] = '图片读取失败：$error';
      return null;
    } finally {
      _inflight.remove(key)?.ignore();
      _notify();
    }
  }

  void _evict() {
    while (_lru.isNotEmpty &&
        (_lru.length > _maxEntries || _totalBytes > _maxTotalBytes)) {
      final oldest = _lru.first;
      _lru.remove(oldest);
      final image = _loaded.remove(oldest);
      if (image != null) _totalBytes -= image.bytes.length;
    }
  }

  /// 清空缓存（退出主机 / 断开重配时释放内存；当前界面会按需重拉）。
  void clear() {
    _loaded.clear();
    _errors.clear();
    _lru.clear();
    _totalBytes = 0;
    _notify();
  }
}
