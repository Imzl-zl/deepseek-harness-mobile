/// **会话图片附件面**（`attachment.read`，只读）的唯一入口。
///
/// 形状出处 `connector/src/dsh/attachments.ts` 与 `connector/src/handlers.ts`：
/// - 请求：`{attachment: ImageAttachmentRef, profile?: 'thumb' | 'preview'}`
/// - 应答：`{image: {mediaType, data(base64), bytes, width, height}}`
///
/// `image` 是信封里的一层，本体由 `model/image_attachment.dart` 的
/// `AttachmentImage.fromWire` 解析（与 `file.read` 的 `{page}` 同一条分层）。
///
/// Note: 取舍见 `.agents/notes/implemented/2026-12-17-image-and-html-preview.md`。
library;

import '../../core/sync_client.dart';
import '../../model/image_attachment.dart';
import '../fields.dart';
import '../reading.dart';

export '../fields.dart';
export '../reading.dart';

const String _kAttachmentRead = 'attachment.read';

/// 读一张会话图片的压缩显示版本（[profile] 决定缩略图或全屏预览档）。
Future<AttachmentImage?> loadAttachmentImage(
  SyncClient client, {
  required ImageAttachmentRef attachment,
  ImageProfile profile = ImageProfile.preview,
}) async {
  final result = await client.call<Object?>(_kAttachmentRead, {
    'attachment': attachment.toWire(),
    'profile': profile.wire,
  });
  return valueOrReport(readAttachmentImage(result), _kAttachmentRead);
}

/// `attachment.read` 的应答 `{image}`。
WireReading<AttachmentImage> readAttachmentImage(Object? result) =>
    readObject(_kAttachmentRead, result, (fields) {
      final image = AttachmentImage.fromWire(fields.requireMap('image'));
      if (image == null) {
        throw const WireFieldError('image 认不出（attachment.read）');
      }
      return image;
    });
