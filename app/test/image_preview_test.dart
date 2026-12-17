/// 会话图片预览（`attachment.read`）与两端压缩的 App 侧回归。
///
/// 守四件事：
/// 1. 线上形状：`ImageAttachmentRef` / `AttachmentImage` 解码与跨端金样一致；
/// 2. 缓存：并发去重、按档位分键、错误映射与重试；
/// 3. 投影：用户 / 助手 / 工具结果里的图片块都进对应条目的 `images`；
/// 4. 界面：缩略图、全屏 lightbox（预览档）、草稿缩略图与三类消息入口。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_mobile/core/connection.dart';
import 'package:dsh_mobile/core/errors.dart';
import 'package:dsh_mobile/core/job.dart';
import 'package:dsh_mobile/core/sync_client.dart';
import 'package:dsh_mobile/data/attachment_images.dart';
import 'package:dsh_mobile/model/chat_item.dart';
import 'package:dsh_mobile/model/image_attachment.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/chat_turns.dart';
import 'package:dsh_mobile/ui/image_gallery.dart';
import 'package:dsh_mobile/wire/rpc/attachment.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';

import 'fake_sync_client.dart';
import 'projection_fixture.dart';

/// 1×1 透明 PNG：用于 `Image.memory` 真实解码路径（不手造假 widget）。
const String _tinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

const ImageAttachmentRef _ref = ImageAttachmentRef(
  attachmentId: 'sha256:abc',
  mediaType: 'image/png',
  bytes: 4506,
  width: 288,
  height: 81,
  name: 'image.png',
);

const ImageAttachmentRef _secondRef = ImageAttachmentRef(
  attachmentId: 'sha256:def',
  mediaType: 'image/webp',
  bytes: 1024,
  width: 64,
  height: 64,
  name: 'second.webp',
);

class _ImageClient extends FakeSyncClient {
  _ImageClient({this.onAttachment});

  final Future<Object?> Function(Map<String, Object?> params)? onAttachment;
  final List<(String, Map<String, Object?>)> calls = [];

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
  Future<void> reconnect() async {}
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
    calls.add((method, Map<String, Object?>.from(params)));
    if (method != 'attachment.read') {
      throw UnimplementedError('测试替身没声明 $method');
    }
    final handler = onAttachment;
    if (handler != null) {
      return await handler(params) as T;
    }
    return <String, Object?>{
          'image': {
            'mediaType': 'image/png',
            'data': _tinyPngBase64,
            'bytes': base64Decode(_tinyPngBase64).length,
            'width': 1,
            'height': 1,
          },
        }
        as T;
  }
}

Map<String, Object?> _goldenSample() {
  final raw = File(
    '../connector/tests/fixtures/wire-shapes.json',
  ).readAsStringSync();
  final golden = (jsonDecode(raw) as Map).cast<String, Object?>();
  final samples = golden['attachment.read'];
  expect(samples, isA<List<Object?>>(), reason: '金样缺 attachment.read');
  return ((samples! as List).first as Map).cast<String, Object?>();
}

void main() {
  setUp(() {
    WireDiagnostics.reset();
    WireDiagnostics.sink = null;
  });

  tearDown(WireDiagnostics.reset);

  group('模型与线上形状', () {
    test('ImageAttachmentRef：合法引用解析并原样往返；缺字段 / 坏类型给 null', () {
      final raw = <String, Object?>{
        'attachmentId': 'sha256:abc',
        'mediaType': 'image/png',
        'bytes': 4506,
        'width': 288,
        'height': 81,
        'name': 'image.png',
        'originalDimensions': {'width': 576, 'height': 162},
      };
      final ref = ImageAttachmentRef.fromWire(raw);
      expect(ref, isNotNull);
      expect(ref!.attachmentId, 'sha256:abc');
      expect(ref.mediaType, 'image/png');
      expect(ref.bytes, 4506);
      expect(ref.width, 288);
      expect(ref.height, 81);
      expect(ref.name, 'image.png');
      expect(ref.originalDimensions, (width: 576, height: 162));
      expect(ref.toWire(), raw);
      expect(ref.aspectRatio, closeTo(288 / 81, 0.0001));

      for (final bad in <Object?>[
        null,
        'not-a-map',
        <String, Object?>{...raw}..remove('attachmentId'),
        <String, Object?>{...raw}..['mediaType'] = 'image/bmp',
        <String, Object?>{...raw}..['bytes'] = 0,
        <String, Object?>{...raw}..['width'] = -1,
      ]) {
        expect(ImageAttachmentRef.fromWire(bad), isNull, reason: '$bad');
      }
      // 坏展示信息不拖垮整张图：名称 / 原始尺寸置空，引用照常保留。
      final unnamed = ImageAttachmentRef.fromWire(<String, Object?>{
        ...raw,
        'name': 42,
        'originalDimensions': '576x162',
      });
      expect(unnamed, isNotNull);
      expect(unnamed!.name, isNull);
      expect(unnamed.originalDimensions, isNull);
    });

    test('AttachmentImage.fromWire：合法 base64 解码；坏 base64 / 缺字段给 null', () {
      final image = AttachmentImage.fromWire({
        'mediaType': 'image/png',
        'data': _tinyPngBase64,
        'bytes': 68,
        'width': 1,
        'height': 1,
      });
      expect(image, isNotNull);
      expect(image!.mediaType, 'image/png');
      expect(image.bytes, base64Decode(_tinyPngBase64));
      expect(image.width, 1);
      expect(image.height, 1);

      expect(
        AttachmentImage.fromWire({
          'mediaType': 'image/png',
          'data': '这不是 base64!!!',
          'width': 1,
          'height': 1,
        }),
        isNull,
      );
      expect(
        AttachmentImage.fromWire({
          'mediaType': 'image/png',
          'data': '',
          'width': 1,
          'height': 1,
        }),
        isNull,
      );
    });

    test('跨端金样 attachment.read 解码得出，坏形状 WireBad 并计数', () {
      final sample = _goldenSample();
      final reading = readAttachmentImage(sample);
      expect(reading, isA<WireOk<AttachmentImage>>());
      final image = (reading as WireOk<AttachmentImage>).value;
      final rawImage = (sample['image']! as Map).cast<String, Object?>();
      expect(image.mediaType, rawImage['mediaType']);
      expect(image.width, rawImage['width']);
      expect(image.height, rawImage['height']);
      expect(image.bytes, base64Decode(rawImage['data']! as String));
      expect(WireDiagnostics.badCount, 0);

      final bad = readAttachmentImage({
        'image': {'mediaType': 'image/webp', 'data': 'AQID'},
      });
      expect(bad, isA<WireBad<AttachmentImage>>());
      expect(valueOrReport(bad, 'attachment.read'), isNull);
      expect(WireDiagnostics.badCount, 1);
    });

    test('loadAttachmentImage 发出完整引用与档位，并解出应答', () async {
      final client = _ImageClient(onAttachment: (_) async => _goldenSample());
      final image = await loadAttachmentImage(
        client,
        attachment: _ref,
        profile: ImageProfile.thumb,
      );
      expect(image, isNotNull);
      expect(image!.mediaType, 'image/webp');
      expect(image.width, 16);
      expect(image.height, 16);
      expect(client.calls, hasLength(1));
      expect(client.calls.single.$1, 'attachment.read');
      expect(client.calls.single.$2, {
        'attachment': _ref.toWire(),
        'profile': 'thumb',
      });
      expect(WireDiagnostics.badCount, 0);
    });
  });

  group('AttachmentImageCache', () {
    test('并发同图同档只发一次请求；命中缓存不再请求；两档分开缓存', () async {
      final gate = Completer<Object?>();
      var requests = 0;
      final client = _ImageClient(
        onAttachment: (params) {
          requests += 1;
          if (params['profile'] == 'thumb') return gate.future;
          return Future.value({
            'image': {
              'mediaType': 'image/webp',
              'data': 'AQID',
              'bytes': 3,
              'width': 16,
              'height': 16,
            },
          });
        },
      );
      final cache = AttachmentImageCache(client.reads);
      addTearDown(cache.dispose);

      final first = cache.load(_ref, ImageProfile.thumb);
      final second = cache.load(_ref, ImageProfile.thumb);
      await Future<void>.delayed(Duration.zero);
      expect(requests, 1, reason: '并发同键只发一次');
      expect(cache.peek(_ref, ImageProfile.thumb), isNull);

      gate.complete({
        'image': {
          'mediaType': 'image/png',
          'data': _tinyPngBase64,
          'bytes': 68,
          'width': 1,
          'height': 1,
        },
      });
      final results = await Future.wait([first, second]);
      expect(results.first, same(results.last));
      expect(cache.peek(_ref, ImageProfile.thumb), isNotNull);

      await cache.load(_ref, ImageProfile.thumb);
      expect(requests, 1, reason: '命中缓存不再发请求');

      final preview = await cache.load(_ref, ImageProfile.preview);
      expect(preview, isNotNull);
      expect(requests, 2, reason: 'preview 是另一档');
      expect(client.calls.map((c) => c.$2['profile']).toList(), [
        'thumb',
        'preview',
      ]);
    });

    test('旧连接器 unsupported 映射成人话；空应答映射形状错；retry 清错重拉', () async {
      var attempt = 0;
      final client = _ImageClient(
        onAttachment: (_) async {
          attempt += 1;
          if (attempt == 1) {
            throw const ProtocolException(
              ErrorCode.connectorUnsupported,
              'attachment.read 尚未实现',
            );
          }
          if (attempt == 2) {
            return {
              'image': {'mediaType': 'image/png', 'data': '!!bad!!'},
            };
          }
          return {
            'image': {
              'mediaType': 'image/png',
              'data': _tinyPngBase64,
              'bytes': 68,
              'width': 1,
              'height': 1,
            },
          };
        },
      );
      final cache = AttachmentImageCache(client.reads);
      addTearDown(cache.dispose);

      expect(await cache.load(_ref, ImageProfile.thumb), isNull);
      expect(cache.errorOf(_ref, ImageProfile.thumb), '这台电脑的连接器版本较旧，不支持图片预览');
      expect(cache.peek(_ref, ImageProfile.thumb), isNull);

      expect(await cache.load(_ref, ImageProfile.thumb, retry: true), isNull);
      expect(cache.errorOf(_ref, ImageProfile.thumb), '电脑侧返回的图片形状认不出');

      final image = await cache.load(_ref, ImageProfile.thumb, retry: true);
      expect(image, isNotNull);
      expect(cache.errorOf(_ref, ImageProfile.thumb), isNull);
      expect(cache.peek(_ref, ImageProfile.thumb), same(image));
      expect(attempt, 3);
    });
  });

  group('投影：三类条目都带 images', () {
    const attachment = <String, Object?>{
      'attachmentId': 'sha256:abc',
      'mediaType': 'image/png',
      'bytes': 4506,
      'width': 288,
      'height': 81,
      'name': 'image.png',
    };

    test('用户消息：图片块进 images，文本照常，坏引用不崩', () {
      final item =
          projectEvent(
                type: 'user/message',
                seq: 1,
                data: <String, Object?>{
                  'id': 'u-1',
                  'source': {'kind': 'user'},
                  'content': [
                    {'type': 'image', 'attachment': attachment},
                    {
                      'type': 'image',
                      'attachment': {'attachmentId': 'x'},
                    },
                    {'type': 'text', 'text': '看看这张'},
                  ],
                },
              ).item!
              as MessageItem;
      expect(item.text, '看看这张');
      expect(item.attachmentCount, 2);
      expect(item.images, hasLength(1));
      expect(item.images.single.attachmentId, 'sha256:abc');
      expect(item.images.single.name, 'image.png');
    });

    test('助手消息：图片块进 images，正文与思考不混', () {
      final item =
          projectEvent(
                type: 'assistant/message',
                seq: 2,
                data: <String, Object?>{
                  'turn': 1,
                  'step': 1,
                  'message': {
                    'role': 'assistant',
                    'id': 'a-1',
                    'content': [
                      {'type': 'reasoning', 'text': '想'},
                      {'type': 'text', 'text': '看图'},
                      {'type': 'image', 'attachment': attachment},
                    ],
                  },
                },
              ).item!
              as MessageItem;
      expect(item.text, '看图');
      expect(item.reasoning, '想');
      expect(item.images, hasLength(1));
      expect(item.images.single.attachmentId, 'sha256:abc');
    });

    test('工具结果：message.content 的图片块进 ToolCallItem.images', () {
      final item =
          projectEvent(
                type: 'tool/result',
                seq: 3,
                data: <String, Object?>{
                  'turn': 1,
                  'step': 1,
                  'message': {
                    'role': 'tool',
                    'source': {'kind': 'tool', 'callId': 'c-1'},
                    'toolCallId': 'c-1',
                    'name': 'read_image',
                    'isError': false,
                    'content': [
                      {'type': 'text', 'text': '已读取图片'},
                      {'type': 'image', 'attachment': attachment},
                    ],
                  },
                },
              ).item!
              as ToolCallItem;
      expect(item.name, 'read_image');
      expect(item.detail, '已读取图片');
      expect(item.images, hasLength(1));
      expect(item.images.single.mediaType, 'image/png');
    });
  });

  group('界面：缩略图 / 全屏预览 / 三处消息入口', () {
    testWidgets('单图：缩略图走 thumb；点开 lightbox 走 preview，可关闭返回', (tester) async {
      final client = _ImageClient();
      final cache = AttachmentImageCache(client.reads);
      addTearDown(cache.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: Scaffold(
            body: SessionImageGallery(images: [_ref], cache: cache),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsOneWidget);
      expect(
        client.calls.map((c) => c.$2['profile']).toList(),
        ['thumb'],
        reason: '气泡里的缩略图只拉 thumb 档',
      );

      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('image.png'), findsOneWidget);
      expect(
        client.calls.map((c) => c.$2['profile']).toList(),
        ['thumb', 'preview'],
        reason: '全屏查看走 preview 档',
      );

      Navigator.of(tester.element(find.byType(PageView))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(find.byType(SessionImageGallery), findsOneWidget);
    });

    testWidgets('多图：64px 方块并排，lightbox 显示 1 / 2', (tester) async {
      final client = _ImageClient();
      final cache = AttachmentImageCache(client.reads);
      addTearDown(cache.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: Scaffold(
            body: SessionImageGallery(
              images: const [_ref, _secondRef],
              cache: cache,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsNWidgets(2));
      await tester.tap(find.byType(Image).first);
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      expect(
        client.calls.where((c) => c.$2['profile'] == 'preview').length,
        2,
        reason: 'lightbox 打开时为多图都拉 preview 档',
      );
    });

    testWidgets('加载失败显示可重试错误；点一下重新拉并成功', (tester) async {
      var attempt = 0;
      final client = _ImageClient(
        onAttachment: (_) async {
          attempt += 1;
          if (attempt == 1) {
            throw const ProtocolException(
              ErrorCode.connectorUnsupported,
              '不支持',
            );
          }
          return {
            'image': {
              'mediaType': 'image/png',
              'data': _tinyPngBase64,
              'bytes': 68,
              'width': 1,
              'height': 1,
            },
          };
        },
      );
      final cache = AttachmentImageCache(client.reads);
      addTearDown(cache.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: Scaffold(
            body: SessionImageGallery(images: [_ref], cache: cache),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsNothing);
      expect(find.byTooltip('这台电脑的连接器版本较旧，不支持图片预览'), findsOneWidget);
      await tester.tap(find.byTooltip('这台电脑的连接器版本较旧，不支持图片预览'));
      await tester.pumpAndSettle();
      expect(attempt, 2);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('用户 / 助手 / 工具卡都能显示图片；文件附件计数只算剩下的文件', (tester) async {
      final client = _ImageClient();
      final cache = AttachmentImageCache(client.reads);
      addTearDown(cache.dispose);
      await cache.load(_ref, ImageProfile.thumb);

      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  UserTurn(
                    '看这张',
                    attachmentCount: 2,
                    images: const [_ref],
                    imageCache: cache,
                  ),
                  const SizedBox(height: 12),
                  AssistantTurn(
                    text: '结果如下',
                    images: const [_ref],
                    imageCache: cache,
                  ),
                  const SizedBox(height: 12),
                  ToolCard(
                    name: 'read_image',
                    status: ToolCallStatus.completed,
                    images: const [_ref],
                    imageCache: cache,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SessionImageGallery), findsNWidgets(3));
      expect(
        find.descendant(
          of: find.byType(SessionImageGallery),
          matching: find.byType(Image),
        ),
        findsNWidgets(3),
        reason: '三处入口各自显示一张图片；不计助手头里的鲸鱼图',
      );
      expect(find.text('1 个文件附件（手机上不显示）'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('草稿缩略图：坏 base64 退化占位，合法 base64 渲染 Image', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: const Scaffold(
            body: Row(
              children: [
                DraftImageThumb(base64Data: '不是 base64'),
                DraftImageThumb(base64Data: _tinyPngBase64),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DraftImageThumb), findsNWidgets(2));
      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
