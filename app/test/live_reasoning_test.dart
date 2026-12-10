/// 流式思考的渲染：折叠行 + 「最后完成段落首行」摘要 + 思考不进正文。
///
/// ## 这一组守什么
///
/// 2026-11-07 的真机症状：生成中满屏是**思考**，而且找不到可点的折叠行 ——
/// 因为宿主的 `reasoning-delta` 被当成正文累加进了同一条流
/// （`core/live_message.dart` 的文件头）。这一组钉三件事：
///
/// 1. 摘要取**最后一个已完成段落**的首行（DSH `ReasoningRow.tsx:17-33`）；
/// 2. 流式条目里思考与正文是**两段**，思考只在折叠行里；
/// 3. 两段都空时才说「正在生成…」。
library;

import 'dart:convert';

import 'package:dsh_mobile/core/live_message.dart';
import 'package:dsh_mobile/ui/chat_turns.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 带小数的 DSH 应用壳（`DshColors` / `DshType` 都要 theme）。
Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: child,
        ),
      ),
    ),
  );
}

void main() {
  group('LiveMessageAssembler 双段快照', () {
    String delta(String type, String text) => jsonEncode({
      'chunk': {'type': type, 'text': text},
    });

    // 两段都至少有两个 part，不能让 StringBuffer 的单 part 快路径冒充缓存。
    LiveMessageAssembler seeded() => LiveMessageAssembler()
      ..accept(stream: 1, rev: 0, payload: delta('reasoning-delta', '先想'))
      ..accept(stream: 1, rev: 1, payload: delta('reasoning-delta', '再想'))
      ..accept(stream: 1, rev: 2, payload: delta('text-delta', '正文'))
      ..accept(stream: 1, rev: 3, payload: delta('text-delta', '继续'));

    test('正文继续时复用多片 reasoning，旧快照不变', () {
      final acc = seeded();
      final before = acc.message;
      expect(before, const LiveMessage(reasoning: '先想再想', text: '正文继续'));

      expect(
        acc.accept(stream: 1, rev: 4, payload: delta('text-delta', '写完')),
        isTrue,
      );
      final after = acc.message;
      expect(after.reasoning, same(before.reasoning));
      expect(after.text, '正文继续写完');
      expect(after.text, isNot(same(before.text)));
      expect(acc.message.text, same(after.text), reason: '没有新写入的重复读也不重折串');
      expect(before.text, '正文继续', reason: '已经交出的快照仍然不可变');

      acc.accept(stream: 1, rev: 5, payload: delta('text-delta', '结束'));
      final continued = acc.message;
      expect(continued.reasoning, same(before.reasoning));
      expect(continued.text, '正文继续写完结束');
    });

    test('思考继续时复用多片 text，两侧写入只使对应段失效', () {
      final acc = seeded();
      final before = acc.message;
      expect(
        acc.accept(stream: 1, rev: 4, payload: delta('reasoning-delta', '确认')),
        isTrue,
      );
      final reasoningChanged = acc.message;
      expect(reasoningChanged.text, same(before.text));
      expect(reasoningChanged.reasoning, '先想再想确认');
      expect(reasoningChanged.reasoning, isNot(same(before.reasoning)));

      acc.accept(stream: 1, rev: 5, payload: delta('reasoning-delta', '定稿'));
      final reasoningContinued = acc.message;
      expect(reasoningContinued.text, same(before.text));
      expect(reasoningContinued.reasoning, '先想再想确认定稿');

      acc.accept(stream: 1, rev: 6, payload: delta('text-delta', '回答'));
      final textChanged = acc.message;
      expect(textChanged.reasoning, same(reasoningContinued.reasoning));
      expect(textChanged.text, '正文继续回答');
      expect(before, const LiveMessage(reasoning: '先想再想', text: '正文继续'));
    });

    test('换 stream 的非显示帧也清空两段，随后仍交出完整双段', () {
      final acc = seeded();
      final before = acc.message;
      expect(
        acc.accept(stream: 2, rev: 0, payload: jsonEncode({'type': 'start'})),
        isFalse,
      );
      expect(acc.message, const LiveMessage());
      expect(acc.stream, 2);
      expect(acc.lastRev, 0);

      acc.accept(stream: 2, rev: 1, payload: delta('reasoning-delta', '重新想想'));
      expect(acc.message, const LiveMessage(reasoning: '重新想想'));
      acc.accept(stream: 2, rev: 2, payload: delta('text-delta', '重新回答'));
      expect(acc.message, const LiveMessage(reasoning: '重新想想', text: '重新回答'));
      expect(before, const LiveMessage(reasoning: '先想再想', text: '正文继续'));
    });

    test('rev 跳号清空两段，下一连续帧仍按现有规则接收', () {
      final acc = seeded();
      final before = acc.message;
      expect(
        acc.accept(stream: 1, rev: 8, payload: delta('reasoning-delta', '丢掉')),
        isFalse,
      );
      expect(acc.message, const LiveMessage());
      expect(acc.lastRev, 8);

      expect(
        acc.accept(stream: 1, rev: 9, payload: delta('text-delta', '续接')),
        isTrue,
      );
      expect(acc.message, const LiveMessage(text: '续接'));
      acc.accept(stream: 1, rev: 10, payload: delta('reasoning-delta', '再想'));
      expect(acc.message, const LiveMessage(reasoning: '再想', text: '续接'));
      expect(before, const LiveMessage(reasoning: '先想再想', text: '正文继续'));
    });
  });

  group('latestCompletedParagraphFirstLine（DSH ReasoningRow.tsx:17-33）', () {
    test('取最后一个已完成段落的首行，而不是第一行', () {
      const reasoning = '开场先想想。\n\n第二段：查了 A 与 B。\n\n第三段还在写';
      expect(latestCompletedParagraphFirstLine(reasoning), '第三段还在写');
    });

    test('末尾段落也参与（流式时它通常还没写完）', () {
      expect(latestCompletedParagraphFirstLine('第一段\n\n第二段'), '第二段');
    });

    test('只含空白的段落不覆盖已有摘要', () {
      expect(
        latestCompletedParagraphFirstLine('有内容的段落\n\n   \n\n\n'),
        '有内容的段落',
      );
    });

    test('没有空行时就是首行', () {
      expect(latestCompletedParagraphFirstLine('一句话的思考'), '一句话的思考');
      expect(latestCompletedParagraphFirstLine('第一行\n第二行'), '第一行');
    });

    test('CRLF 与只含制表符的空行也算段落分隔', () {
      expect(latestCompletedParagraphFirstLine('第一段\r\n\r\n第二段\r\n'), '第二段');
      expect(latestCompletedParagraphFirstLine('第一段\n\t\n第二段'), '第二段');
    });
  });

  group('LiveAssistantTurn', () {
    testWidgets('只有思考：出现「思考过程」折叠行，不出现"正在生成…"', (tester) async {
      await _pump(
        tester,
        const LiveAssistantTurn(LiveMessage(reasoning: '第一段思考。\n\n第二段思考。')),
      );
      expect(find.text('思考过程'), findsOneWidget);
      expect(find.text('正在生成…'), findsNothing);
      // 收起态的摘要 = 最后完成段落的首行。
      expect(find.text('第二段思考。'), findsOneWidget);
    });

    testWidgets('思考与正文分两段：正文照常渲染', (tester) async {
      await _pump(
        tester,
        const LiveAssistantTurn(
          LiveMessage(reasoning: '想好了。', text: '这是回答正文。'),
        ),
      );
      expect(find.text('思考过程'), findsOneWidget);
      expect(find.textContaining('这是回答正文', findRichText: true), findsOneWidget);
    });

    testWidgets('两段都空：说「正在生成…」', (tester) async {
      await _pump(tester, const LiveAssistantTurn(LiveMessage()));
      expect(find.text('正在生成…'), findsOneWidget);
      expect(find.text('思考过程'), findsNothing);
    });

    testWidgets('点开思考行：完整思考才出现', (tester) async {
      const reasoning = '第一段：先看现状。\n\n第二段：再定方案。';
      await _pump(
        tester,
        const LiveAssistantTurn(LiveMessage(reasoning: reasoning)),
      );
      // 收起时正文一个字都不在树里。
      expect(find.textContaining('第一段', findRichText: true), findsNothing);

      await tester.tap(find.text('思考过程'));
      await tester.pumpAndSettle();

      expect(find.textContaining('第一段', findRichText: true), findsOneWidget);
      expect(find.textContaining('第二段', findRichText: true), findsOneWidget);
    });
  });
}
