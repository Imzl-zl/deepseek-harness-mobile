/// 会话图片附件的引用与下载结果（`attachment.read`，契约 §5.7 / 附件）。
///
/// 形状出处：
/// - 事件内容块里的图片引用：`{type:'image', attachment: ImageAttachmentRef}`
///   （`packages/attachment/attachment/src/types.ts:11-32`、`packages/client/ui-tool/.../image-card-model.ts:111-148`）；
/// - 连接器 `attachment.read` 的压缩图片应答：`{image: {mediaType, data, bytes, width, height}}`
///   （`connector/src/dsh/attachments.ts`）。
///
/// Note: 取舍见 `.agents/notes/implemented/2026-12-17-image-and-html-preview.md`。
library;

import 'dart:convert';
import 'dart:typed_data';

/// 显示档位：`thumb`（气泡 / 工具卡缩略图）或 `preview`（全屏查看）。
enum ImageProfile {
  thumb('thumb', 480),
  preview('preview', 1600);

  const ImageProfile(this.wire, this.maxEdge);

  final String wire;

  /// 连接器压缩目标的长边像素（`connector/src/dsh/attachments.ts` 的 `PROFILES`）。
  final int maxEdge;
}

/// DSH 的 `ImageAttachmentRef`（事件记录里的持久图片引用）。
class ImageAttachmentRef {
  const ImageAttachmentRef({
    required this.attachmentId,
    required this.mediaType,
    required this.bytes,
    required this.width,
    required this.height,
    this.name,
    this.originalDimensions,
  });

  static const Set<String> _mediaTypes = {
    'image/png',
    'image/jpeg',
    'image/webp',
    'image/gif',
  };

  /// 解析事件 `content[i].attachment`；认不出就 `null`（不丢块，其余字段照旧）。
  static ImageAttachmentRef? fromWire(Object? value) {
    if (value is! Map) return null;
    final id = value['attachmentId'];
    final mediaType = value['mediaType'];
    final bytes = value['bytes'];
    final width = value['width'];
    final height = value['height'];
    if (id is! String || id.isEmpty || id.length > 256) return null;
    if (mediaType is! String || !_mediaTypes.contains(mediaType)) return null;
    if (bytes is! int || bytes <= 0) return null;
    if (width is! int || width <= 0 || height is! int || height <= 0) {
      return null;
    }
    final rawName = value['name'];
    final name = rawName is String && rawName.isNotEmpty ? rawName : null;
    ({int width, int height})? original;
    final rawOriginal = value['originalDimensions'];
    if (rawOriginal is Map) {
      final w = rawOriginal['width'];
      final h = rawOriginal['height'];
      if (w is int && w > 0 && h is int && h > 0) {
        original = (width: w, height: h);
      }
    }
    return ImageAttachmentRef(
      attachmentId: id,
      mediaType: mediaType,
      bytes: bytes,
      width: width,
      height: height,
      name: name,
      originalDimensions: original,
    );
  }

  final String attachmentId;
  final String mediaType;
  final int bytes;
  final int width;
  final int height;
  final String? name;
  final ({int width, int height})? originalDimensions;

  /// 发回 `attachment.read` 的完整引用（连接器据此向宿主 `readImageRequest` 校验）。
  Map<String, Object?> toWire() => {
    'attachmentId': attachmentId,
    'mediaType': mediaType,
    'bytes': bytes,
    'width': width,
    'height': height,
    if (name != null) 'name': name,
    if (originalDimensions case final dims?)
      'originalDimensions': {'width': dims.width, 'height': dims.height},
  };

  /// 同一张图的引用相同（`attachmentId` 是内容摘要，其余字段用于宿主校验）。
  bool sameRef(ImageAttachmentRef other) =>
      attachmentId == other.attachmentId &&
      mediaType == other.mediaType &&
      bytes == other.bytes &&
      width == other.width &&
      height == other.height &&
      name == other.name;

  /// 宽高比（给单图缩略框算比例，避免解码前等到布局抖动）。
  double get aspectRatio => height <= 0 ? 1 : width / height;
}

/// 连接器返回的一张压缩后图片（`attachment.read` 的 `image` 信封）。
class AttachmentImage {
  const AttachmentImage({
    required this.bytes,
    required this.mediaType,
    required this.width,
    required this.height,
  });

  /// 解析 `reader` 层交出的 `image` 对象；base64 坏或字段缺失都 `null`。
  static AttachmentImage? fromWire(Object? value) {
    if (value is! Map) return null;
    final mediaType = value['mediaType'];
    final data = value['data'];
    final width = value['width'];
    final height = value['height'];
    if (mediaType is! String || mediaType.isEmpty) return null;
    if (data is! String || data.isEmpty) return null;
    if (width is! int || width <= 0 || height is! int || height <= 0) {
      return null;
    }
    final Uint8List bytes;
    try {
      bytes = base64Decode(data);
    } on FormatException {
      return null;
    }
    if (bytes.isEmpty) return null;
    return AttachmentImage(
      bytes: bytes,
      mediaType: mediaType,
      width: width,
      height: height,
    );
  }

  final Uint8List bytes;
  final String mediaType;
  final int width;
  final int height;
}
