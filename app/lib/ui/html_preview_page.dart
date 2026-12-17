/// HTML 沙箱预览页与代码块预览入口（对应 DSH `ui-sidebar-documentpreview/html`）。
///
/// 两处入口共用同一个页面：
/// - 对话里 ` ```html ` 代码块的「预览」按钮（`HtmlCodePreviewButton`）；
/// - 文件页 `.html` / `.htm` 的「预览 / 源码」切换。
///
/// 原生视图在 `platform/html_preview_view.dart`（Android 系统 WebView，离线沙箱）。
///
/// Note: 取舍见 `.agents/notes/implemented/2026-12-17-image-and-html-preview.md`。
library;

import 'package:flutter/material.dart';

import '../platform/html_preview_view.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import 'dsh_app_bar.dart';

/// 代码块语言是否为 HTML（HTML / HTM，大小写不敏感）。
bool isHtmlLanguage(String? language) {
  final lang = language?.trim().toLowerCase();
  return lang == 'html' || lang == 'htm';
}

/// 路径后缀是否为 HTML 文档。
bool isHtmlPath(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.html') || lower.endsWith('.htm');
}

/// 全屏 HTML 预览页（离线沙箱）。
class HtmlPreviewPage extends StatelessWidget {
  const HtmlPreviewPage({
    super.key,
    required this.html,
    this.title = 'HTML 预览',
  });

  final String html;
  final String title;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final platformView = buildHtmlPreviewView(html: html);
    return Scaffold(
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: c.layer1,
        foregroundColor: c.labelPrimary,
        leading: DshAppBarButton(
          icon: 'chevronLeft',
          tooltip: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        ),
      ),
      body: platformView ?? const _HtmlUnsupportedNotice(),
    );
  }
}

/// 代码块头部里的「预览」小按钮（仅 HTML 代码块显示）。
class HtmlCodePreviewButton extends StatelessWidget {
  const HtmlCodePreviewButton({super.key, required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Tooltip(
      message: '预览 HTML',
      child: Semantics(
        button: true,
        label: '预览 HTML',
        child: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Material(
            color: c.brandSoft,
            borderRadius: BorderRadius.circular(999),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => HtmlPreviewPage(html: code),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DshIcon('globe', size: 12, color: c.brandInk),
                    const SizedBox(width: 4),
                    Text(
                      '预览',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: c.brandInk,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HtmlUnsupportedNotice extends StatelessWidget {
  const _HtmlUnsupportedNotice();

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DshIcon('globe', size: 28, color: c.labelTertiary),
            const SizedBox(height: 12),
            Text(
              'HTML 预览目前仅支持在 Android 上渲染',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: c.labelSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
