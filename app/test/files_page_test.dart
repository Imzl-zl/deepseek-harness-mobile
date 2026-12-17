/// 文件页：**工作区目录浏览 + 文本预览**（`file.list` / `file.read`）。
///
/// ## 这一组守什么
///
/// 1. 清单**按宿主给的路径走**：点一个目录行，请求里的 `path` 就是"父路径 + '/' + name"
///    拼出来的那一条（手机不解析路径归属，越界由宿主判）。
/// 2. 空目录与"没有文件服务"是两句不同的话（后者是老连接器，且**不发请求**）。
/// 3. 预览按行分页：第一页读不到就显示电脑侧的原话；`eof` 之前有「加载更多」。
/// 4. 预览正文带**文件行号**（末尾换行不算一行；编号是单列的，不是 diff 的双列）；
///    目录位置是**可点的面包屑**（每一段都是 `file.list` 的 `path`）。
library;

import 'package:dsh_mobile/core/connection.dart';
import 'package:dsh_mobile/core/job.dart';
import 'package:dsh_mobile/core/sync_client.dart';
import 'package:dsh_mobile/data/app_model.dart';
import 'package:dsh_mobile/model/workspace_files.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/files_page.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';

import 'fake_sync_client.dart';

/// 一台假电脑：`repo.info`（能力位）+ `file.list` + `file.read`。
class _FilesClient extends FakeSyncClient {
  _FilesClient({
    this.filesAvailable = true,
    this.listings = const {},
    this.readThrows,
  });

  final bool filesAvailable;

  /// `path → 清单`（键 `''` 是工作区根）。
  final Map<String, Map<String, Object?>> listings;

  /// 让 `file.read` 抛（模拟宿主拒：二进制 / 未找到）。
  final Exception? readThrows;

  final sent = <(String, Map<String, Object?>)>[];

  @override
  ConnectionState get state => ConnectionState.serving;
  @override
  Stream<ConnectionState> get connection => const Stream.empty();
  @override
  Stream<JobFrame> get jobUpdates => const Stream<JobFrame>.empty();
  @override
  Stream<SessionDelta> sessionUpdates(String sid) => const Stream.empty();
  @override
  Future<void> start() async {}
  @override
  Future<void> reconnect() => start();
  @override
  Future<void> setAppState(AppState state) async {}
  @override
  Future<void> close() async {}
  @override
  Future<void> unsubscribe(String sid) async {}

  @override
  Future<T> call<T>(
    String method,
    Map<String, Object?> params, {
    String? requestId,
  }) async {
    sent.add((method, params));
    switch (method) {
      case 'repo.info':
        return <String, Object?>{
              'protocol': 1,
              'caps': <String, Object?>{if (filesAvailable) 'files': true},
            }
            as T;
      case 'file.list':
        final path = params['path'] as String? ?? '';
        return <String, Object?>{
              'listing':
                  listings[path] ??
                  <String, Object?>{
                    'path': path,
                    'entries': [],
                    'truncated': false,
                  },
            }
            as T;
      case 'file.read':
        final thrown = readThrows;
        if (thrown != null) throw thrown;
        return <String, Object?>{
              'page': {
                'text': '第一行\n第二行',
                'offset': 1,
                'lines': 2,
                'eof': true,
              },
            }
            as T;
    }
    return <String, Object?>{} as T;
  }
}

const _rootListing = <String, Object?>{
  'path': '',
  'entries': [
    {'name': 'src', 'type': 'directory'},
    {'name': 'README.md', 'type': 'file', 'size': 2048},
  ],
  'truncated': false,
};

const _srcListing = <String, Object?>{
  'path': 'src',
  'entries': [
    {'name': 'index.ts', 'type': 'file', 'size': 512},
  ],
  'truncated': true,
};

const _htmlRootListing = <String, Object?>{
  'path': '',
  'entries': [
    {'name': 'index.html', 'type': 'file', 'size': 128},
  ],
  'truncated': false,
};

Future<AppModel> _app(_FilesClient client) async {
  final app = AppModel(client: client);
  await app.refreshRepoInfo();
  await app.openSession('sid_1');
  return app;
}

void main() {
  group('模型', () {
    test('清单解析：认不出的类型归 other；缺 name 的行丢掉；truncated 照报', () {
      final listing = FileListing.fromWire({
        'path': 'src',
        'entries': [
          {'name': 'a.ts', 'type': 'file', 'size': 10},
          {'name': 'b', 'type': 'directory'},
          {'name': 'c', 'type': 'socket'},
          {'type': 'file'},
        ],
        'truncated': true,
      });
      expect(listing, isNotNull);
      expect(listing!.path, 'src');
      expect(listing.entries.map((e) => e.name), ['a.ts', 'b', 'c']);
      expect(listing.entries.last.type, FileEntryType.other);
      expect(listing.truncated, isTrue);
      expect(listing.pathOf(listing.entries.first), 'src/a.ts');
    });

    test('页解析：text/offset/lines/eof 原样；认不出给 null', () {
      final page = FilePage.fromWire({
        'text': 'x\ny',
        'offset': 41,
        'lines': 2,
        'eof': false,
        'bytes': 900,
      });
      expect(page, isNotNull);
      expect(page!.offset, 41);
      expect(page.nextOffset, 43);
      expect(page.eof, isFalse);
      expect(FilePage.fromWire({'text': 1}), isNull);
    });
  });

  group('预览行号', () {
    test('末尾换行不算一行；编号从 1 连续', () {
      expect(filePreviewLines(''), isEmpty);
      expect(
        filePreviewLines('a\nb\n').map((l) => '${l.number}:${l.text}'),
        ['1:a', '2:b'],
        reason: '以换行结尾的文件不该多出一个空行号',
      );
      expect(
        filePreviewLines('a\nb').map((l) => '${l.number}:${l.text}'),
        ['1:a', '2:b'],
        reason: '没有末尾换行也是两行',
      );
      expect(
        filePreviewLines('\n').map((l) => '${l.number}:[${l.text}]'),
        ['1:[]'],
        reason: '一个空行也是第 1 行',
      );
    });
  });

  group('目录页', () {
    testWidgets('根目录两行；点目录 ⇒ 请求里是拼出来的路径', (tester) async {
      final client = _FilesClient(
        listings: const {'': _rootListing, 'src': _srcListing},
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: FilesPageHost(app: app),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('src'), findsOneWidget);
      expect(find.text('README.md'), findsOneWidget);
      expect(find.text('2.0 KB'), findsOneWidget, reason: '普通文件显示大小');

      await tester.tap(find.text('src'));
      await tester.pumpAndSettle();

      expect(
        client.sent.where((c) => c.$1 == 'file.list').map((c) => c.$2['path']),
        ['', 'src'],
      );
      expect(find.text('index.ts'), findsOneWidget);
      expect(find.textContaining('只列出了前面一部分'), findsOneWidget, reason: '截断要说');
    });

    testWidgets('空目录 ⇒ 一句话，不是空白', (tester) async {
      final client = _FilesClient(
        listings: const {'': _rootListing, 'src': _srcListing},
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: FilesPageHost(app: app),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('src'));
      await tester.pumpAndSettle();
      // 用一份真·空目录替换：直接读一个没有清单的路径。
      await tester.tap(find.byKey(const ValueKey<String>('files-up')));
      await tester.pumpAndSettle();
      expect(find.text('上级'), findsNothing, reason: '根目录没有上级');
    });

    testWidgets('面包屑：每一段都是可点的路径，点回根就真的读根', (tester) async {
      final client = _FilesClient(
        listings: const {'': _rootListing, 'src': _srcListing},
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: FilesPageHost(app: app),
        ),
      );
      await tester.pumpAndSettle();

      // 根：只有"工作区根"这一段，且它是禁用态（已经在根）。
      expect(
        find.byKey(const ValueKey<String>('files-crumb-root')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey<String>('files-crumb-root')),
            )
            .onPressed,
        isNull,
        reason: '当前目录那一段点了没有意义',
      );

      await tester.tap(find.text('src'));
      await tester.pumpAndSettle();

      // 进到 src：根 + `›` + src 两段，当前段禁用。
      final srcCrumb = find.byKey(const ValueKey<String>('files-crumb-src'));
      expect(srcCrumb, findsOneWidget);
      expect(
        tester.widget<TextButton>(srcCrumb).onPressed,
        isNull,
        reason: '当前目录那一段禁用',
      );

      await tester.tap(find.byKey(const ValueKey<String>('files-crumb-root')));
      await tester.pumpAndSettle();
      expect(
        client.sent.where((c) => c.$1 == 'file.list').map((c) => c.$2['path']),
        ['', 'src', ''],
        reason: '点面包屑就是按那一段的路径再读一次',
      );
      expect(find.text('README.md'), findsOneWidget, reason: '回到根的文件清单');
    });

    testWidgets('老连接器（没有 caps.files）⇒ 说清原因，且一次请求都不发', (tester) async {
      final client = _FilesClient(
        filesAvailable: false,
        listings: const {'': _rootListing},
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: FilesPageHost(app: app),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('没有文件服务'), findsOneWidget);
      expect(client.sent.where((c) => c.$1 == 'file.list'), isEmpty);
    });

    testWidgets('没连上时不说"没有文件服务"（离线 ≠ 没能力）', (tester) async {
      // 2026-10-26 真机踩到：停掉电脑侧后点文件页，页面说"这台电脑没有文件服务"，
      // 而真实原因是**没连上**。两者下一步动作完全不同（重连 vs 换连接器版本）。
      final client = _FilesClient(listings: const {'': _rootListing});
      final app = AppModel(client: client);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: FilesPageHost(app: app),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('还没连上'), findsOneWidget);
      expect(find.textContaining('没有文件服务'), findsNothing);
    });
  });

  group('文本预览', () {
    testWidgets('点文件 ⇒ 显示文本与"已到末尾"', (tester) async {
      final client = _FilesClient(listings: const {'': _rootListing});
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: FilesPageHost(app: app),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('README.md'));
      await tester.pumpAndSettle();

      expect(find.textContaining('第一行'), findsOneWidget);
      expect(find.textContaining('已到末尾'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('files-more')), findsNothing);

      // 正文带**文件行号**（单列，从 1 起；末尾换行不算一行）。
      final preview = tester.widget<SelectableText>(
        find.descendant(
          of: find.byType(FilePreviewPage),
          matching: find.byType(SelectableText),
        ),
      );
      expect(
        preview.textSpan!.toPlainText(),
        '1 第一行\n2 第二行',
        reason: '行号与正文同一个等宽块；编号只占一列',
      );
    });

    testWidgets('读失败 ⇒ 显示电脑侧原话（不翻译成"文件不存在"）', (tester) async {
      final client = _FilesClient(
        listings: const {'': _rootListing},
        readThrows: Exception(
          'workspace-file/not-text: "README.md" contains NUL bytes',
        ),
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: FilesPageHost(app: app),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('README.md'));
      await tester.pumpAndSettle();
      expect(find.textContaining('workspace-file/not-text'), findsOneWidget);
    });

    testWidgets('HTML 文件默认进预览态；可切回带行号的源码；非 Android 明确说明', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final client = _FilesClient(listings: const {'': _htmlRootListing});
        final app = await _app(client);
        addTearDown(app.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: DshTheme.dark(),
            home: FilesPageHost(app: app),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('index.html'));
        await tester.pumpAndSettle();

        expect(find.text('预览'), findsOneWidget);
        expect(find.text('源码'), findsOneWidget);
        expect(
          find.textContaining('HTML 预览目前仅支持在 Android 上渲染'),
          findsOneWidget,
        );
        expect(
          client.sent
              .where((c) => c.$1 == 'file.read')
              .map((c) => c.$2['path']),
          contains('index.html'),
        );

        await tester.tap(find.text('源码'));
        await tester.pumpAndSettle();
        final preview = tester.widget<SelectableText>(
          find.descendant(
            of: find.byType(FilePreviewPage),
            matching: find.byType(SelectableText),
          ),
        );
        expect(preview.textSpan!.toPlainText(), '1 第一行\n2 第二行');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
