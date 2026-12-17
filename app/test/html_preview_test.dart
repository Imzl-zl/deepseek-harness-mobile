/// HTML 沙箱预览的 App 侧回归。
///
/// 守两处入口与平台边界：
/// - 代码块：` ```html ` / ` ```htm ` 才有「预览」入口，其他语言没有；
/// - 文件页的 `.html` / `.htm` 走预览/源码切换；
/// - 非 Android 平台不崩，明确说明仅 Android 支持；
/// - Android 侧装配的是原生平台视图 `dsh-html-view`（StandardMessageCodec 传 html）。
library;

import 'package:dsh_mobile/platform/html_preview_view.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/dsh_markdown.dart';
import 'package:dsh_mobile/ui/html_preview_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart' show StandardMessageCodec;
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, Widget body) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: DshTheme.dark(),
      home: Scaffold(body: SingleChildScrollView(child: body)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('识别规则', () {
    test('isHtmlLanguage：html / htm 大小写与空白都认，其他语言不认', () {
      expect(isHtmlLanguage('html'), isTrue);
      expect(isHtmlLanguage(' HTML '), isTrue);
      expect(isHtmlLanguage('htm'), isTrue);
      expect(isHtmlLanguage('dart'), isFalse);
      expect(isHtmlLanguage('xml'), isFalse);
      expect(isHtmlLanguage(null), isFalse);
      expect(isHtmlLanguage(''), isFalse);
    });

    test('isHtmlPath：按后缀判 .html / .htm（大小写不敏感）', () {
      expect(isHtmlPath('index.html'), isTrue);
      expect(isHtmlPath('web/Page.HTM'), isTrue);
      expect(isHtmlPath('README.md'), isFalse);
      expect(isHtmlPath('html-notes.txt'), isFalse);
    });
  });

  group('平台视图装配', () {
    test('Android 返回原生 dsh-html-view；其他平台返回 null', () {
      try {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        expect(htmlPreviewViewSupported, isTrue);
        final view = buildHtmlPreviewView(html: '<h1>你好</h1>');
        expect(view, isA<AndroidView>());
        final android = view! as AndroidView;
        expect(android.viewType, kDshHtmlPreviewViewType);
        expect(android.creationParams, {'html': '<h1>你好</h1>'});
        expect(android.creationParamsCodec, isA<StandardMessageCodec>());

        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        expect(htmlPreviewViewSupported, isFalse);
        expect(buildHtmlPreviewView(html: '<h1>你好</h1>'), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('全屏预览页', () {
    testWidgets('非 Android：明确说明暂不支持，不崩', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: DshTheme.dark(),
            home: const HtmlPreviewPage(
              html: '<h1>你好</h1>',
              title: 'demo.html',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('demo.html'), findsOneWidget);
        expect(find.text('HTML 预览目前仅支持在 Android 上渲染'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('Markdown HTML 代码块入口', () {
    testWidgets('html 代码块显示 HTML 标签与预览按钮，点开进预览页', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await _pump(
          tester,
          const DshMarkdown('看这个页面：\n\n```html\n<h1>你好</h1>\n```\n'),
        );

        expect(find.text('HTML'), findsOneWidget);
        expect(find.byTooltip('预览 HTML'), findsOneWidget);
        expect(find.text('预览'), findsOneWidget);

        await tester.tap(find.byTooltip('预览 HTML'));
        await tester.pumpAndSettle();

        expect(find.byType(HtmlPreviewPage), findsOneWidget);
        final page = tester.widget<HtmlPreviewPage>(
          find.byType(HtmlPreviewPage),
        );
        expect(page.html, contains('<h1>你好</h1>'));
        expect(find.text('HTML 预览目前仅支持在 Android 上渲染'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('htm 语言也认；非 html 代码块没有预览入口', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await _pump(
          tester,
          const DshMarkdown(
            '```htm\n<p>hi</p>\n```\n\n```dart\nvoid main() {}\n```\n',
          ),
        );
        expect(find.byTooltip('预览 HTML'), findsOneWidget);
        expect(find.text('dart'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
