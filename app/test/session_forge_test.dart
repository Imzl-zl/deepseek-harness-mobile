import 'package:dsh_mobile/model/chat_item.dart';
import 'package:dsh_mobile/model/session_forge.dart';
import 'package:dsh_mobile/theme/dsh_colors.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/session_drawer.dart';
import 'package:dsh_mobile/ui/session_forge_badges.dart';
import 'package:dsh_mobile/ui/session_home_cards.dart';
import 'package:dsh_mobile/wire/rpc/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ForgeChangeRequestState _crState({
  String url = 'https://github.com/org/repo/pull/1',
  int number = 1,
  String title = 'PR',
  String state = 'open',
  bool draft = false,
  ForgeChecksRollup checksRollup = ForgeChecksRollup.none,
  String reviewDecision = 'none',
  String mergeability = 'mergeable',
}) => ForgeChangeRequestState(
  url: url,
  number: number,
  title: title,
  state: state,
  draft: draft,
  checksRollup: checksRollup,
  reviewDecision: reviewDecision,
  mergeability: mergeability,
);

Widget _wrap(Widget child, {Brightness brightness = Brightness.dark}) =>
    MaterialApp(
      theme: brightness == Brightness.dark ? DshTheme.dark() : DshTheme.light(),
      home: Scaffold(body: child),
    );

void main() {
  group('SessionForgeFacts 领域规则（对齐 DSH rc5）', () {
    test('toneOf 覆盖全部六态与 blocked 三个判定条件', () {
      expect(toneOf(null), ForgeChangeRequestTone.unknown);
      expect(
        toneOf(_crState(state: 'merged', draft: true)),
        ForgeChangeRequestTone.merged,
      );
      expect(
        toneOf(_crState(state: 'closed', draft: true)),
        ForgeChangeRequestTone.closed,
      );
      expect(
        toneOf(
          _crState(
            draft: true,
            checksRollup: ForgeChecksRollup.failure,
            reviewDecision: 'changes-requested',
            mergeability: 'conflicting',
          ),
        ),
        ForgeChangeRequestTone.draft,
        reason: 'open draft 永远是 draft，不升级为 blocked（status.ts:63）',
      );
      expect(
        toneOf(_crState(checksRollup: ForgeChecksRollup.failure)),
        ForgeChangeRequestTone.blocked,
      );
      expect(
        toneOf(_crState(reviewDecision: 'changes-requested')),
        ForgeChangeRequestTone.blocked,
      );
      expect(
        toneOf(_crState(mergeability: 'conflicting')),
        ForgeChangeRequestTone.blocked,
      );
      expect(
        toneOf(
          _crState(
            checksRollup: ForgeChecksRollup.pending,
            reviewDecision: 'review-required',
            mergeability: 'unknown',
          ),
        ),
        ForgeChangeRequestTone.open,
        reason: '等待中 checks / review / unknown mergeability 保持 open',
      );
    });

    test('rowChecksOf 在 merged / closed / unknown 下永远为 none', () {
      expect(
        rowChecksOf(
          const SessionForgeChangeRequest(
            url: 'https://github.com/org/repo/pull/1',
            state: null,
            tone: ForgeChangeRequestTone.unknown,
          ),
        ),
        ForgeChecksRollup.none,
      );
      expect(
        rowChecksOf(
          SessionForgeChangeRequest(
            url: 'https://github.com/org/repo/pull/1b',
            state: _crState(
              state: 'unexpected',
              checksRollup: ForgeChecksRollup.failure,
            ),
            tone: ForgeChangeRequestTone.unknown,
          ),
        ),
        ForgeChecksRollup.none,
        reason: 'unknown 态绝不叠加 CI 检查圆点',
      );
      expect(
        parseForgeChangeRequestStatesMap({
          'https://github.com/org/repo/pull/99': {
            'url': 'https://github.com/org/repo/pull/99',
            'number': 99,
            'title': 'invalid state',
            'state': 'weird',
            'draft': false,
            'checksRollup': 'failure',
            'reviewDecision': 'none',
            'mergeability': 'unknown',
          },
        }),
        isEmpty,
        reason: '非法生命周期 state 在解析边界收敛为未知',
      );
      for (final terminal in const [
        ('merged', ForgeChangeRequestTone.merged),
        ('closed', ForgeChangeRequestTone.closed),
      ]) {
        final entry = SessionForgeChangeRequest(
          url: 'https://github.com/org/repo/pull/2',
          state: _crState(
            state: terminal.$1,
            checksRollup: ForgeChecksRollup.failure,
          ),
          tone: terminal.$2,
        );
        expect(rowChecksOf(entry), ForgeChecksRollup.none);
      }
      final openPending = SessionForgeChangeRequest(
        url: 'https://github.com/org/repo/pull/3',
        state: _crState(checksRollup: ForgeChecksRollup.pending),
        tone: ForgeChangeRequestTone.open,
      );
      expect(rowChecksOf(openPending), ForgeChecksRollup.pending);
    });

    test('sessionForgeFacts 过滤 dismissed、按紧急度稳定排序、全空返回 null', () {
      expect(
        sessionForgeFacts(worktree: null, bindings: const [], states: const {}),
        isNull,
      );
      expect(
        sessionForgeFacts(
          worktree: null,
          bindings: const [
            ForgeChangeRequestBinding(
              url: 'https://github.com/org/repo/pull/1',
              origin: 'created',
              dismissed: true,
            ),
          ],
          states: const {},
        ),
        isNull,
      );

      final facts = sessionForgeFacts(
        worktree: const ForgeWorktreeInfo(
          path: '/repo/.wt/a',
          branch: 'dsh-a',
          from: 'origin/main',
          baseCommit: 'abc',
          repositoryRoot: '/repo',
        ),
        bindings: const [
          ForgeChangeRequestBinding(
            url: 'https://github.com/org/repo/pull/10',
            origin: 'created',
            dismissed: false,
          ),
          ForgeChangeRequestBinding(
            url: 'https://github.com/org/repo/pull/11',
            origin: 'created',
            dismissed: false,
          ),
          ForgeChangeRequestBinding(
            url: 'https://github.com/org/repo/pull/12',
            origin: 'referenced',
            dismissed: false,
          ),
          ForgeChangeRequestBinding(
            url: 'https://github.com/org/repo/pull/13',
            origin: 'created',
            dismissed: true,
          ),
          ForgeChangeRequestBinding(
            url: 'https://github.com/org/repo/pull/14',
            origin: 'tracked',
            dismissed: false,
          ),
          ForgeChangeRequestBinding(
            url: 'https://github.com/org/repo/pull/15',
            origin: 'tracked',
            dismissed: false,
          ),
        ],
        states: {
          'https://github.com/org/repo/pull/10': _crState(
            url: 'https://github.com/org/repo/pull/10',
            number: 10,
            state: 'closed',
          ),
          'https://github.com/org/repo/pull/11': _crState(
            url: 'https://github.com/org/repo/pull/11',
            number: 11,
            state: 'merged',
          ),
          // pull/12 无状态 → unknown
          'https://github.com/org/repo/pull/13': _crState(
            url: 'https://github.com/org/repo/pull/13',
            number: 13,
            checksRollup: ForgeChecksRollup.failure,
          ),
          'https://github.com/org/repo/pull/14': _crState(
            url: 'https://github.com/org/repo/pull/14',
            number: 14,
            state: 'open',
          ),
          'https://github.com/org/repo/pull/15': _crState(
            url: 'https://github.com/org/repo/pull/15',
            number: 15,
            state: 'open',
          ),
        },
      );
      expect(facts, isNotNull);
      expect(facts!.worktree?.branch, 'dsh-a');
      // dismissed 的 pull/13 必须排除；其余按 open(14,15 保序) → unknown(12) → merged(11) → closed(10)
      expect(facts.changeRequests.map((entry) => entry.url).toList(), const [
        'https://github.com/org/repo/pull/14',
        'https://github.com/org/repo/pull/15',
        'https://github.com/org/repo/pull/12',
        'https://github.com/org/repo/pull/11',
        'https://github.com/org/repo/pull/10',
      ]);
      expect(
        facts.topChangeRequest?.url,
        'https://github.com/org/repo/pull/14',
      );
    });
  });

  group('wire/rpc/session.dart 解码', () {
    setUp(WireDiagnostics.reset);

    test('readSessionList 关联行投影与顶层 forgeChangeRequestStates', () {
      const url = 'https://github.com/org/repo/pull/41';
      final reading = readSessionList({
        'sessions': [
          {
            'sid': 'sid_1',
            'updatedAt': 1000,
            'running': false,
            'blank': false,
            'subagent': false,
            'projections': {
              'kind': 'sequenced',
              'asOfSeq': 4,
              'values': {
                'title': '发布 2.1.0',
                'forgeWorktree': {
                  'path': '/repo/.wt/release',
                  'branch': 'dsh-release',
                  'from': 'origin/main',
                  'baseCommit': 'deadbeef',
                  'repositoryRoot': '/repo',
                },
                'forgeChangeRequests': [
                  {'url': url, 'origin': 'created', 'dismissed': false},
                ],
              },
            },
          },
        ],
        'forgeChangeRequestStates': {
          url: {
            'url': url,
            'number': 41,
            'title': 'chore(release): 2.1.0',
            'state': 'merged',
            'draft': false,
            'checksRollup': 'success',
            'reviewDecision': 'none',
            'mergeability': 'unknown',
          },
        },
      });

      expect(reading, isA<WireOk<List<SessionSummary>>>());
      final summary = (reading as WireOk<List<SessionSummary>>).value.single;
      expect(summary.forge?.worktree?.branch, 'dsh-release');
      expect(
        summary.forge?.topChangeRequest?.tone,
        ForgeChangeRequestTone.merged,
      );
      expect(summary.forge?.topChangeRequest?.state?.number, 41);
      expect(WireDiagnostics.badCount, 0);
    });

    test(
      'readSessionList 解码 DSH 0.4.0 的 sessionWorktree 投影（与 forgeWorktree 同形）',
      () {
        final reading = readSessionList({
          'sessions': [
            {
              'sid': 'sid_040',
              'updatedAt': 1000,
              'running': false,
              'blank': false,
              'subagent': false,
              'projections': {
                'kind': 'sequenced',
                'asOfSeq': 4,
                'values': {
                  'title': '0.4.0 工作树会话',
                  'sessionWorktree': {
                    'path': '/repo/.wt/v040',
                    'branch': 'dsh-v040',
                    'from': null,
                    'baseCommit': 'cafebabe',
                    'repositoryRoot': '/repo',
                  },
                },
              },
            },
          ],
        });
        expect(reading, isA<WireOk<List<SessionSummary>>>());
        final summary = (reading as WireOk<List<SessionSummary>>).value.single;
        expect(summary.forge?.worktree?.branch, 'dsh-v040');
        expect(summary.forge?.worktree?.from, isNull);
        expect(summary.forge?.changeRequests, isEmpty);
        expect(WireDiagnostics.badCount, 0);
      },
    );

    test('老连接器缺 forgeChangeRequestStates 与投影键时不计数、forge 为 null', () {
      final reading = readSessionList({
        'sessions': [
          {
            'sid': 'sid_old',
            'updatedAt': 500,
            'running': false,
            'blank': false,
            'subagent': false,
          },
        ],
      });
      expect(reading, isA<WireOk<List<SessionSummary>>>());
      final summary = (reading as WireOk<List<SessionSummary>>).value.single;
      expect(summary.forge, isNull);
      expect(WireDiagnostics.badCount, 0);
    });

    test('非法 forgeChangeRequestStates 记一次诊断但不丢会话行', () {
      final reading = readSessionList({
        'sessions': [
          {
            'sid': 'sid_bad_states',
            'updatedAt': 500,
            'running': false,
            'blank': false,
            'subagent': false,
          },
        ],
        'forgeChangeRequestStates': 'not-a-map',
      });
      expect(reading, isA<WireOk<List<SessionSummary>>>());
      expect((reading as WireOk<List<SessionSummary>>).value, hasLength(1));
      expect(WireDiagnostics.badCount, 1);
    });
  });

  group('UI 徽标与无障碍语义（首页卡片 + 抽屉）', () {
    testWidgets('SessionHomeRowTile 呈现 worktree + merged 紫色徽标、无障碍名且不抢行点击', (
      tester,
    ) async {
      var tapped = false;
      final facts = sessionForgeFacts(
        worktree: const ForgeWorktreeInfo(
          path: '/repo/.wt/a',
          branch: 'dsh-a',
          from: null,
          baseCommit: 'abc',
          repositoryRoot: '/repo',
        ),
        bindings: const [
          ForgeChangeRequestBinding(
            url: 'https://github.com/org/repo/pull/41',
            origin: 'created',
            dismissed: false,
          ),
        ],
        states: {
          'https://github.com/org/repo/pull/41': _crState(
            url: 'https://github.com/org/repo/pull/41',
            number: 41,
            state: 'merged',
            checksRollup: ForgeChecksRollup.success,
          ),
        },
      );
      await tester.pumpWidget(
        _wrap(
          SessionHomeRowTile(
            session: DrawerSession(
              sid: 'sid_1',
              title: '发布任务',
              preview: '3 条',
              timeLabel: '2 分钟',
              forge: facts,
            ),
            onTap: () => tapped = true,
            onLongPress: () {},
          ),
        ),
      );

      expect(find.bySemanticsLabel('在自己的工作树中'), findsOneWidget);
      expect(find.bySemanticsLabel('变更请求状态：已合并'), findsOneWidget);
      final glyph = tester.widget<ChangeRequestGlyph>(
        find.byType(ChangeRequestGlyph),
      );
      expect(glyph.tone, ForgeChangeRequestTone.merged);
      expect(glyph.color, DshColors.stateDone);
      expect(glyph.checks, ForgeChecksRollup.none);

      // 点在徽标上仍触发整行打开会话，徽标不抢夺点击
      await tester.tap(find.byType(ChangeRequestGlyph));
      await tester.pump();
      expect(tapped, isTrue);
    });

    testWidgets(
      'blocked + checks=failure 念出检查失败；closed 用 stateError 且不含 checks',
      (tester) async {
        final blockedFacts = sessionForgeFacts(
          worktree: null,
          bindings: const [
            ForgeChangeRequestBinding(
              url: 'https://github.com/org/repo/pull/50',
              origin: 'created',
              dismissed: false,
            ),
          ],
          states: {
            'https://github.com/org/repo/pull/50': _crState(
              url: 'https://github.com/org/repo/pull/50',
              number: 50,
              checksRollup: ForgeChecksRollup.failure,
            ),
          },
        );
        final closedFacts = sessionForgeFacts(
          worktree: null,
          bindings: const [
            ForgeChangeRequestBinding(
              url: 'https://github.com/org/repo/pull/51',
              origin: 'created',
              dismissed: false,
            ),
          ],
          states: {
            'https://github.com/org/repo/pull/51': _crState(
              url: 'https://github.com/org/repo/pull/51',
              number: 51,
              state: 'closed',
              checksRollup: ForgeChecksRollup.failure,
            ),
          },
        );

        await tester.pumpWidget(
          _wrap(
            Column(
              children: [
                SessionForgeBadges(facts: blockedFacts!),
                SessionForgeBadges(facts: closedFacts!),
              ],
            ),
            brightness: Brightness.light,
          ),
        );

        expect(find.bySemanticsLabel('变更请求状态：需要处理 · 检查失败'), findsOneWidget);
        expect(find.bySemanticsLabel('变更请求状态：关闭'), findsOneWidget);
        final glyphs = tester
            .widgetList<ChangeRequestGlyph>(find.byType(ChangeRequestGlyph))
            .toList();
        expect(glyphs[0].color, DshLightColors.labelTertiary);
        expect(glyphs[0].checks, ForgeChecksRollup.failure);
        expect(glyphs[1].color, DshLightColors.stateError);
        expect(glyphs[1].checks, ForgeChecksRollup.none);
      },
    );

    testWidgets('SessionDrawer 抽屉行同步渲染 forge 徽标与无障碍名', (tester) async {
      final facts = sessionForgeFacts(
        worktree: const ForgeWorktreeInfo(
          path: '/repo/.wt/b',
          branch: 'dsh-b',
          from: null,
          baseCommit: '123',
          repositoryRoot: '/repo',
        ),
        bindings: const [
          ForgeChangeRequestBinding(
            url: 'https://github.com/org/repo/pull/60',
            origin: 'created',
            dismissed: false,
          ),
        ],
        states: const {},
      );
      await tester.pumpWidget(
        _wrap(
          SessionDrawer(
            sections: [
              DrawerSection(
                label: 'dsh-mobile',
                sessions: [
                  DrawerSession(
                    sid: 'sid_drawer_1',
                    title: '抽屉里的会话',
                    preview: '2 条',
                    timeLabel: '刚刚',
                    forge: facts,
                  ),
                ],
              ),
            ],
            connection: const DrawerConnection(
              name: '我的电脑',
              detail: '已连接',
              platform: 'Windows',
              online: true,
            ),
            footItems: const [],
            onOpenSession: (_) {},
            onNewSession: () {},
            onClose: () {},
          ),
        ),
      );

      expect(find.bySemanticsLabel('在自己的工作树中'), findsOneWidget);
      expect(find.bySemanticsLabel('变更请求状态：未知'), findsOneWidget);
    });
  });
}
