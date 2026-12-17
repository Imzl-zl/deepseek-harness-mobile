/// 会话图片缩略图、全屏预览与草稿缩略图。
///
/// 对齐 DSH `packages/client/ui-attachment/src/MessageImage.tsx`：
/// - 单图按 `singleFit`（长边 240dp、比例夹在 0.25~4、不放大）铺开；
/// - 多图 64×64 方块网格；点击进全屏 lightbox，支持双指缩放与左右滑动切换。
///
/// 图片字节按需走 `AttachmentImageCache` → 连接器 `attachment.read`（`thumb` / `preview` 两档，
/// 电脑侧已用宿主 `readImageRequest` 压到目标尺寸）。手机不直接画原图、不新增平台插件。
///
/// Note: 取舍见 `.agents/notes/implemented/2026-12-17-image-and-html-preview.md`。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/attachment_images.dart';
import '../model/image_attachment.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';

/// 打开全屏图片预览：支持多图左右切换与双指缩放。
void openSessionImagePreview(
  BuildContext context, {
  required List<ImageAttachmentRef> images,
  required int initialIndex,
  AttachmentImageCache? cache,
}) {
  if (images.isEmpty) return;
  final index = initialIndex.clamp(0, images.length - 1);
  unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) =>
            _ImageLightboxPage(images: images, index: index, cache: cache),
      ),
    ),
  );
}

/// 单图缩略框尺寸（照 DSH `MessageImage.tsx:36-48` 的 `singleFit`）。
({double width, double height}) _singleFit(ImageAttachmentRef ref) {
  final natural = ref.aspectRatio;
  final ratio = natural.clamp(0.25, 4.0).toDouble();
  final boxW = ratio >= 1 ? 240.0 : 240.0 * ratio;
  final boxH = ratio >= 1 ? 240.0 / ratio : 240.0;
  final scale = math.min(1.0, math.min(ref.width / boxW, ref.height / boxH));
  return (
    width: math.max(1.0, (boxW * scale).roundToDouble()),
    height: math.max(1.0, (boxH * scale).roundToDouble()),
  );
}

/// 消息 / 工具卡里的图片组。
class SessionImageGallery extends StatelessWidget {
  const SessionImageGallery({
    super.key,
    required this.images,
    this.cache,
    this.alignEnd = false,
    this.tileSize = 64,
    this.compact = false,
  });

  final List<ImageAttachmentRef> images;
  final AttachmentImageCache? cache;

  /// 用户消息靠右、助手/工具卡靠左。
  final bool alignEnd;

  /// 多图方块边长（消息里 64、工具卡里可用更紧凑值）。
  final double tileSize;

  /// `true` 时即使只有一张也按方块比例展示（工具卡用）。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (images.isEmpty) return const SizedBox.shrink();
    final alignment = alignEnd ? WrapAlignment.end : WrapAlignment.start;
    final multiple = compact || images.length > 1;
    if (multiple) {
      return Wrap(
        alignment: alignment,
        spacing: 6,
        runSpacing: 6,
        children: [
          for (var i = 0; i < images.length; i += 1)
            _ImageTile(
              ref: images[i],
              cache: cache,
              size: tileSize,
              onTap: () => openSessionImagePreview(
                context,
                images: images,
                initialIndex: i,
                cache: cache,
              ),
            ),
        ],
      );
    }
    final fit = _singleFit(images.first);
    return Align(
      alignment: alignEnd ? Alignment.centerRight : Alignment.centerLeft,
      child: _ImageTile(
        ref: images.first,
        cache: cache,
        width: fit.width,
        height: fit.height,
        onTap: () => openSessionImagePreview(
          context,
          images: images,
          initialIndex: 0,
          cache: cache,
        ),
      ),
    );
  }
}

class _ImageTile extends StatelessWidget {
  const _ImageTile({
    required this.ref,
    required this.cache,
    required this.onTap,
    this.size,
    this.width,
    this.height,
  });

  final ImageAttachmentRef ref;
  final AttachmentImageCache? cache;
  final VoidCallback onTap;
  final double? size;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final w = width ?? size ?? 64;
    final h = height ?? size ?? 64;
    final name = ref.name ?? '图片';
    return Semantics(
      button: true,
      label: '查看图片 $name',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: w,
            height: h,
            decoration: BoxDecoration(
              color: c.layer2,
              border: Border.all(color: c.borderL2, width: 0.7),
              borderRadius: BorderRadius.circular(12),
            ),
            child: _SessionImageBody(
              ref: ref,
              cache: cache,
              profile: ImageProfile.thumb,
              fit: BoxFit.cover,
            ),
          ),
        ),
      ),
    );
  }
}

/// 按需拉取并展示一张会话图片（缩略图 / 全屏共用）。
class _SessionImageBody extends StatefulWidget {
  const _SessionImageBody({
    required this.ref,
    required this.cache,
    required this.profile,
    required this.fit,
  });

  final ImageAttachmentRef ref;
  final AttachmentImageCache? cache;
  final ImageProfile profile;
  final BoxFit fit;

  @override
  State<_SessionImageBody> createState() => _SessionImageBodyState();
}

class _SessionImageBodyState extends State<_SessionImageBody> {
  @override
  void initState() {
    super.initState();
    _ensureLoaded();
  }

  @override
  void didUpdateWidget(covariant _SessionImageBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ref.attachmentId != widget.ref.attachmentId ||
        oldWidget.profile != widget.profile ||
        oldWidget.cache != widget.cache) {
      _ensureLoaded();
    }
  }

  void _ensureLoaded() {
    final cache = widget.cache;
    if (cache == null) return;
    if (cache.peek(widget.ref, widget.profile) != null ||
        cache.errorOf(widget.ref, widget.profile) != null) {
      return;
    }
    // `load` 不在启动时同步通知，只会在 Future 完成后通知，所以 initState 可直呼。
    unawaited(cache.load(widget.ref, widget.profile));
  }

  @override
  Widget build(BuildContext context) {
    final cache = widget.cache;
    if (cache == null) return const _ImagePlaceholder(icon: 'deliverDoc');
    return ListenableBuilder(
      listenable: cache,
      builder: (context, _) {
        final image = cache.peek(widget.ref, widget.profile);
        if (image != null) {
          return Image.memory(
            image.bytes,
            fit: widget.fit,
            gaplessPlayback: true,
            errorBuilder: (context, _, _) =>
                const _ImagePlaceholder(icon: 'warningTriangle'),
          );
        }
        final error = cache.errorOf(widget.ref, widget.profile);
        if (error != null) {
          return _ImageError(
            message: error,
            onRetry: () =>
                unawaited(cache.load(widget.ref, widget.profile, retry: true)),
          );
        }
        return const _ImagePlaceholder(loading: true);
      },
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder({this.icon, this.loading = false});

  final String? icon;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Center(
      child: loading
          ? SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: c.labelSecondary,
              ),
            )
          : DshIcon(icon ?? 'deliverDoc', size: 18, color: c.labelTertiary),
    );
  }
}

class _ImageError extends StatelessWidget {
  const _ImageError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Semantics(
      button: true,
      label: '图片加载失败，点击重试：$message',
      child: Tooltip(
        message: message,
        child: InkWell(
          onTap: onRetry,
          child: ColoredBox(
            color: c.layer2,
            child: Center(
              child: DshIcon('refresh', size: 16, color: c.labelSecondary),
            ),
          ),
        ),
      ),
    );
  }
}

/// 全屏图片预览（黑底；多图可滑动切换；单图可双指缩放）。
class _ImageLightboxPage extends StatefulWidget {
  const _ImageLightboxPage({
    required this.images,
    required this.index,
    required this.cache,
  });

  final List<ImageAttachmentRef> images;
  final int index;
  final AttachmentImageCache? cache;

  @override
  State<_ImageLightboxPage> createState() => _ImageLightboxPageState();
}

class _ImageLightboxPageState extends State<_ImageLightboxPage> {
  late final PageController _controller = PageController(
    initialPage: widget.index,
  );
  late int _current = widget.index;

  @override
  void initState() {
    super.initState();
    final cache = widget.cache;
    if (cache != null) {
      for (final ref in widget.images) {
        unawaited(cache.load(ref, ImageProfile.preview));
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.images[_current];
    final title = current.name ?? '图片';
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            PageView.builder(
              controller: _controller,
              itemCount: widget.images.length,
              onPageChanged: (index) => setState(() => _current = index),
              itemBuilder: (context, index) => InteractiveViewer(
                minScale: 1,
                maxScale: 5,
                child: SizedBox.expand(
                  child: _SessionImageBody(
                    ref: widget.images[index],
                    cache: widget.cache,
                    profile: ImageProfile.preview,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 6,
              left: 6,
              right: 6,
              child: Row(
                children: [
                  _LightboxButton(
                    icon: 'close',
                    tooltip: '关闭',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (widget.images.length > 1)
                    Text(
                      '${_current + 1} / ${widget.images.length}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LightboxButton extends StatelessWidget {
  const _LightboxButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final String icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: 0.14),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Center(child: DshIcon(icon, size: 18, color: Colors.white)),
          ),
        ),
      ),
    );
  }
}

/// 输入栏草稿附件里的图片缩略图（28×28）。
class DraftImageThumb extends StatefulWidget {
  const DraftImageThumb({super.key, required this.base64Data, this.size = 28});

  final String base64Data;
  final double size;

  @override
  State<DraftImageThumb> createState() => _DraftImageThumbState();
}

class _DraftImageThumbState extends State<DraftImageThumb> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(covariant DraftImageThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.base64Data != widget.base64Data) _decode();
  }

  void _decode() {
    try {
      _bytes = base64Decode(widget.base64Data);
    } on FormatException {
      _bytes = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final bytes = _bytes;
    return ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: Container(
        width: widget.size,
        height: widget.size,
        color: c.layer3,
        child: bytes == null
            ? Center(
                child: DshIcon('deliverDoc', size: 14, color: c.labelSecondary),
              )
            : Image.memory(
                bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (context, _, _) => Center(
                  child: DshIcon(
                    'deliverDoc',
                    size: 14,
                    color: c.labelSecondary,
                  ),
                ),
              ),
      ),
    );
  }
}
