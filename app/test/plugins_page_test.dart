/// 插件中心：三段已安装 IA、列表 → 详情、真实内置配置写回、bundle 级启停。
library;

import 'package:dsh_mobile/core/connection.dart';
import 'package:dsh_mobile/core/errors.dart';
import 'package:dsh_mobile/core/job.dart';
import 'package:dsh_mobile/core/sync_client.dart';
import 'package:dsh_mobile/data/app_model.dart';
import 'package:dsh_mobile/model/builtin_config.dart';
import 'package:dsh_mobile/model/plugins.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/dsh_switch.dart';
import 'package:dsh_mobile/ui/plugins_page.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';

import 'fake_sync_client.dart';

Map<String, Object?> _agentLoopGroup() => <String, Object?>{
  'id': 'agent-loop',
  'title': 'Agent 循环',
  'summary': '控制 Agent 派发工具调用的方式。',
  'sections': <Object?>[
    <String, Object?>{
      'id': 'values',
      'title': '并行工具调用',
      'ns': 'agent-loop',
      'revision': 0,
      'fields': <Object?>[
        <String, Object?>{
          'key': 'maxParallelToolCalls',
          'path': <String>['maxParallelToolCalls'],
          'kind': 'number',
          'label': '并行工具调用数',
          'help': '同一步内最多同时运行多少个可并行的调用。',
          'min': 1,
          'step': 1,
          'value': 10,
          'defaultValue': 10,
          'overridden': false,
        },
      ],
    },
  ],
};

Map<String, Object?> _shellGroup() => <String, Object?>{
  'id': 'shell',
  'title': '终端',
  'summary': '限制每条命令最多能跑多久、最多输出多少内容。',
  'sections': <Object?>[
    <String, Object?>{
      'id': 'values',
      'title': '命令执行',
      'ns': 'pwsh-sandbox',
      'revision': 0,
      'fields': <Object?>[
        <String, Object?>{
          'key': 'timeoutMs',
          'path': <String>['timeoutMs'],
          'kind': 'number',
          'label': '命令超时（毫秒）',
          'help': '单条命令允许运行多久，超时即终止。',
          'unit': '毫秒',
          'min': 1,
          'step': 1,
          'value': 120000,
          'defaultValue': 120000,
          'overridden': false,
        },
        <String, Object?>{
          'key': 'maxOutputBytes',
          'path': <String>['maxOutputBytes'],
          'kind': 'number',
          'label': '单流输出上限（字节）',
          'help': '超出部分会转存到临时文件，而不是被丢弃。',
          'unit': '字节',
          'min': 1,
          'step': 1,
          'value': 64000,
          'defaultValue': 64000,
          'overridden': false,
        },
      ],
    },
  ],
};

Map<String, Object?> _subagentGroup() => <String, Object?>{
  'id': 'subagent',
  'title': '子智能体',
  'summary': '设置子智能体的递归层级、数量和模型。',
  'sections': <Object?>[
    <String, Object?>{
      'id': 'limits',
      'title': '运行限制',
      'ns': 'subagent',
      'revision': 0,
      'fields': <Object?>[
        <String, Object?>{
          'key': 'maxDepth',
          'path': <String>['maxDepth'],
          'kind': 'number',
          'label': '最大递归深度',
          'help': '限制 Agent 创建子智能体的递归层级。0 = 禁用子智能体。',
          'min': 0,
          'step': 1,
          'value': 1,
          'defaultValue': 1,
          'overridden': false,
        },
        <String, Object?>{
          'key': 'maxActiveSubagents',
          'path': <String>['maxActiveSubagents'],
          'kind': 'number',
          'label': '子智能体并行数量上限',
          'help': '同一主 Agent 下，所有递归层级同时存活的子智能体总数。',
          'min': 1,
          'step': 1,
          'value': 8,
          'defaultValue': 8,
          'overridden': false,
        },
      ],
    },
    <String, Object?>{
      'id': 'models',
      'title': '模型选择',
      'description': '开启后，Agent 可以从下方授权模型中为每个子智能体选择模型。',
      'ns': 'subagent-model-selection-settings',
      'revision': 0,
      'fields': <Object?>[
        <String, Object?>{
          'key': 'enabled',
          'path': <String>['enabled'],
          'kind': 'boolean',
          'label': '允许 Agent 为子智能体选择模型',
          'help': '关闭后，子智能体使用配置的默认模型或继承父 Agent 的模型。',
          'value': false,
          'defaultValue': false,
          'overridden': false,
        },
        <String, Object?>{
          'key': 'defaultModel',
          'path': <String>['defaultModel'],
          'kind': 'modelRoute',
          'label': '子智能体默认模型',
          'help': '父智能体未指定模型时使用此项。',
          'value': null,
          'defaultValue': null,
          'overridden': false,
        },
        <String, Object?>{
          'key': 'allowedModels',
          'path': <String>['allowedModels'],
          'kind': 'modelRouteList',
          'label': 'Agent 可选择的模型',
          'help': '开启后，Agent 可以从这些授权模型中为每个子智能体选择提供方与模型。',
          'value': <Object?>[],
          'defaultValue': <Object?>[],
          'overridden': false,
        },
      ],
    },
  ],
};

Map<String, Object?> _modelCatalogReply() => <String, Object?>{
  'available': true,
  'catalog': <String, Object?>{
    'default': <String, Object?>{
      'provider': 'deepseek',
      'model': 'deepseek-chat',
    },
    'routableProviders': <Object?>['deepseek'],
    'groups': <Object?>[
      <String, Object?>{
        'id': 'deepseek',
        'name': 'DeepSeek',
        'models': <Object?>[
          <String, Object?>{'id': 'deepseek-chat', 'name': 'DeepSeek Chat'},
          <String, Object?>{
            'id': 'deepseek-reasoner',
            'name': 'DeepSeek Reasoner',
          },
        ],
      },
    ],
    'failures': <Object?>[],
  },
};

class _PluginClient extends FakeSyncClient {
  _PluginClient({
    this.pluginsAvailable = true,
    this.pluginConfigsAvailable = true,
    this.rows = const <Map<String, Object?>>[],
    List<Map<String, Object?>> bundles = const [],
    List<Map<String, Object?>> builtinGroups = const [],
    this.modelCatalogReplies = const [],
    this.jobStatuses = const [],
    this.conflictMessage,
    this.toggleResult,
  }) : bundles = [
         for (final bundle in bundles) Map<String, Object?>.from(bundle),
       ],
       builtinGroups = [
         for (final group in builtinGroups) Map<String, Object?>.from(group),
       ];

  final bool pluginsAvailable;
  final bool pluginConfigsAvailable;
  final List<Map<String, Object?>> rows;
  final List<Map<String, Object?>> bundles;
  final List<Map<String, Object?>> builtinGroups;
  final List<Map<String, Object?>> modelCatalogReplies;
  final List<Map<String, Object?>> jobStatuses;

  /// 非 null 时 `plugin.saveBuiltinConfig` 抛 `settings/conflict`。
  final String? conflictMessage;

  /// `plugin.setEnabled` 的指定回执；null 时回请求值 + applied。
  final Map<String, Object?>? toggleResult;

  int statusPolls = 0;
  int modelCatalogCalls = 0;
  final sent = <(String, Map<String, Object?>, String?)>[];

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
    switch (method) {
      case 'repo.info':
        return <String, Object?>{
              'protocol': 1,
              'caps': <String, Object?>{
                'plugins': pluginsAvailable,
                'pluginConfigs': pluginConfigsAvailable,
              },
            }
            as T;
      case 'plugin.list':
        sent.add((method, params, requestId));
        return <String, Object?>{'plugins': rows} as T;
      case 'plugin.listBundles':
        sent.add((method, params, requestId));
        return <String, Object?>{'bundles': bundles} as T;
      case 'plugin.setEnabled':
        sent.add((method, params, requestId));
        final override = toggleResult;
        if (override != null) return override as T;
        final id = params['id'];
        final enabled = params['enabled'] == true;
        for (final row in rows) {
          if (row['entryId'] == id) row['enabled'] = enabled;
        }
        return <String, Object?>{
              'name': id,
              'enabled': enabled,
              'application': 'applied',
            }
            as T;
      case 'plugin.setBundleEnabled':
        sent.add((method, params, requestId));
        final name = params['name'];
        final enabled = params['enabled'] == true;
        for (final bundle in bundles) {
          if (bundle['name'] == name) bundle['enabled'] = enabled;
        }
        return <String, Object?>{
              'name': name,
              'enabled': enabled,
              'application': 'applied',
            }
            as T;
      case 'plugin.builtinConfigs':
        sent.add((method, params, requestId));
        return <String, Object?>{'groups': builtinGroups} as T;
      case 'plugin.saveBuiltinConfig':
        sent.add((method, params, requestId));
        final conflict = conflictMessage;
        if (conflict != null) {
          throw ProtocolException(ErrorCode.settingsConflict, conflict);
        }
        return <String, Object?>{'group': _applySave(params)} as T;
      case 'session.modelCatalog':
        final index = modelCatalogCalls < modelCatalogReplies.length
            ? modelCatalogCalls
            : modelCatalogReplies.length - 1;
        modelCatalogCalls += 1;
        return (modelCatalogReplies.isEmpty
                ? <String, Object?>{'available': false}
                : modelCatalogReplies[index])
            as T;
      case 'plugin.install':
      case 'plugin.remove':
        sent.add((method, params, requestId));
        return <String, Object?>{'requestId': requestId} as T;
      case 'plugin.installStatus':
        sent.add((method, params, requestId));
        final id = params['requestId'] as String? ?? '';
        final index = statusPolls < jobStatuses.length
            ? statusPolls
            : jobStatuses.length - 1;
        statusPolls += 1;
        return (jobStatuses.isEmpty
                ? <String, Object?>{'requestId': id, 'status': 'unknown'}
                : jobStatuses[index])
            as T;
      case 'plugin.cancelInstall':
        sent.add((method, params, requestId));
        return <String, Object?>{'status': 'cancelled'} as T;
    }
    return <String, Object?>{} as T;
  }

  Map<String, Object?> _applySave(Map<String, Object?> params) {
    final groupIndex = builtinGroups.indexWhere(
      (group) => group['id'] == params['groupId'],
    );
    if (groupIndex < 0) throw StateError('unknown group');
    final group = builtinGroups[groupIndex];
    final sections = [
      for (final item in (group['sections']! as List))
        Map<String, Object?>.from(item! as Map),
    ];
    final sectionIndex = sections.indexWhere(
      (section) => section['id'] == params['sectionId'],
    );
    final section = sections[sectionIndex];
    final fields = [
      for (final item in (section['fields']! as List))
        Map<String, Object?>.from(item! as Map),
    ];
    final ops = (params['ops']! as List).cast<Map>();
    for (final op in ops) {
      final path = (op['path']! as List).cast<String>();
      final field = fields.firstWhere(
        (item) => _samePath((item['path']! as List).cast<String>(), path),
      );
      if (op['reset'] == true) {
        field['value'] = field['defaultValue'];
        field['overridden'] = false;
      } else {
        field['value'] = op['value'];
        field['overridden'] = true;
      }
    }
    section['fields'] = fields;
    section['revision'] = (section['revision']! as num).toInt() + 1;
    sections[sectionIndex] = section;
    final next = <String, Object?>{...group, 'sections': sections};
    builtinGroups[groupIndex] = next;
    return next;
  }
}

bool _samePath(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

Future<AppModel> _app(_PluginClient client) async {
  final app = AppModel(client: client);
  await app.refreshRepoInfo();
  return app;
}

Widget _host(AppModel app) => MaterialApp(
  theme: DshTheme.dark(),
  home: PluginsPageHost(app: app),
);

void _useTallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  group('模型', () {
    test('bundle 的官方/可选/meta 字段都从宿主行解出', () {
      final bundle = PluginBundle.fromWire(<String, Object?>{
        'name': '@deepseek-ai/dsh-experimental-session-titles-bundle',
        'version': '0.3.0-rc.5',
        'installed': false,
        'enabled': true,
        'official': true,
        'optional': true,
        'removable': false,
        'meta': <String, Object?>{
          'title': <String, Object?>{'zh': '会话标题', 'en': 'Session titles'},
          'description': '自动为会话起标题',
        },
        'description': 'raw description',
      })!;
      expect(bundle.official, isTrue);
      expect(bundle.optional, isTrue);
      expect(bundle.displayName, '会话标题');
      expect(bundle.summary, '自动为会话起标题');
      expect(bundle.canToggle, isTrue);
    });

    test('内置配置默认值/覆盖标记/模型路由都解得出', () {
      final group = BuiltinConfigGroup.fromWire(_subagentGroup())!;
      expect(group.fieldCount, 5);
      final enabled = group.sections[1].fields[0];
      expect(enabled.kind, BuiltinFieldKind.boolean);
      expect(enabled.booleanValue, isFalse);
      final route = group.sections[1].fields[1];
      expect(route.kind, BuiltinFieldKind.modelRoute);
      expect(route.modelRoute, isNull);
      expect(group.sections[0].fields[0].numericValue, 1);
    });
  });

  group('已安装页：三段 IA', () {
    testWidgets('三段呈现；折叠不藏已启用项，展开显示全部', (tester) async {
      final client = _PluginClient(
        builtinGroups: [_agentLoopGroup()],
        bundles: <Map<String, Object?>>[
          <String, Object?>{
            'name': 'dsh-official-on',
            'enabled': true,
            'official': true,
            'optional': true,
            'installed': false,
            'meta': <String, Object?>{'title': '开发者工具'},
          },
          <String, Object?>{
            'name': 'dsh-official-off',
            'enabled': false,
            'official': true,
            'optional': true,
            'installed': false,
            'meta': <String, Object?>{'title': '另一个实验'},
          },
          <String, Object?>{
            'name': '@acme/tool',
            'version': '1.2.3',
            'enabled': true,
            'installed': true,
            'official': false,
          },
        ],
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      expect(find.text('内置插件配置'), findsOneWidget);
      expect(find.text('官方实验与可选'), findsOneWidget);
      expect(find.text('其他已安装包'), findsOneWidget);
      expect(find.text('Agent 循环'), findsOneWidget);
      expect(find.text('开发者工具'), findsOneWidget);
      expect(find.text('另一个实验'), findsNothing);
      expect(find.text('已启用 1 / 2'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-official-toggle')),
      );
      await tester.pumpAndSettle();
      expect(find.text('另一个实验'), findsOneWidget);
      expect(find.text('开发者工具'), findsOneWidget);
    });

    testWidgets('孤儿插件行并入「其他已安装包」，不另开第四段', (tester) async {
      final client = _PluginClient(
        rows: <Map<String, Object?>>[
          <String, Object?>{
            'entryId': 'include',
            'moduleName': 'cordis:include',
            'enabled': true,
          },
        ],
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      expect(find.text('其他已安装包'), findsOneWidget);
      expect(find.text('未归属任何包的插件行（1）'), findsOneWidget);
      expect(find.text('cordis:include'), findsOneWidget);
      expect(find.text('不属于任何包的插件行'), findsNothing);
    });

    testWidgets('行主体进详情，开关是另一个命中区', (tester) async {
      final client = _PluginClient(
        bundles: <Map<String, Object?>>[
          <String, Object?>{
            'name': 'dsh-official-off',
            'enabled': false,
            'official': false,
            'optional': false,
            'installed': true,
            'meta': <String, Object?>{'title': '另一个实验'},
          },
        ],
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      final toggle = find.byKey(
        const ValueKey<String>('plugin-bundle-switch-dsh-official-off'),
      );
      final row = find.byKey(
        const ValueKey<String>('plugin-bundle-open-dsh-official-off'),
      );
      expect(tester.getSize(toggle).height, greaterThanOrEqualTo(44));
      expect(tester.getSize(row).height, greaterThanOrEqualTo(60));

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final calls = client.sent.where(
        (call) => call.$1 == 'plugin.setBundleEnabled',
      );
      expect(calls.length, 1);
      expect(calls.single.$2, {'name': 'dsh-official-off', 'enabled': true});
      expect(calls.single.$3, isNotNull);
      expect(find.text('包级开关'), findsNothing, reason: '点开关不推详情');

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('包级开关'), findsOneWidget);
    });

    testWidgets('没有 pluginConfigs 能力位就不发内置配置请求', (tester) async {
      final client = _PluginClient(
        pluginConfigsAvailable: false,
        builtinGroups: [_agentLoopGroup()],
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      expect(find.text('内置插件配置'), findsNothing);
      expect(
        client.sent.where((call) => call.$1 == 'plugin.builtinConfigs'),
        isEmpty,
      );
    });

    testWidgets('空清单与老连接器是两句不同的话', (tester) async {
      final empty = await _app(_PluginClient());
      addTearDown(empty.dispose);
      await tester.pumpWidget(_host(empty));
      await tester.pumpAndSettle();
      expect(find.text('这台电脑没有可管理的插件。'), findsOneWidget);

      final legacyClient = _PluginClient(
        pluginsAvailable: false,
        pluginConfigsAvailable: false,
      );
      final legacy = await _app(legacyClient);
      addTearDown(legacy.dispose);
      await tester.pumpWidget(_host(legacy));
      await tester.pumpAndSettle();
      expect(find.textContaining('没有插件服务'), findsOneWidget);
      expect(
        legacyClient.sent.where((call) => call.$1 == 'plugin.list'),
        isEmpty,
      );
      expect(
        legacyClient.sent.where((call) => call.$1 == 'plugin.builtinConfigs'),
        isEmpty,
      );
    });
  });

  group('内置配置详情', () {
    testWidgets('Agent 循环：数值 + 默认值 → 保存 → 恢复默认', (tester) async {
      final client = _PluginClient(builtinGroups: [_agentLoopGroup()]);
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-config-open-agent-loop')),
      );
      await tester.pumpAndSettle();
      expect(find.text('并行工具调用数'), findsWidgets);
      expect(find.textContaining('默认 10'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).first, '3');
      await tester.tap(find.byKey(const ValueKey<String>('builtin-save')));
      await tester.pumpAndSettle();

      final saves = client.sent
          .where((call) => call.$1 == 'plugin.saveBuiltinConfig')
          .toList();
      expect(saves.length, 1);
      expect(saves.single.$2['groupId'], 'agent-loop');
      expect(saves.single.$2['sectionId'], 'values');
      expect(saves.single.$2['expectedRevision'], 0);
      expect(saves.single.$2['ops'], [
        {
          'path': ['maxParallelToolCalls'],
          'value': 3,
        },
      ]);
      expect(saves.single.$3, isNotNull);
      expect(find.text('已覆盖'), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).last)
            .controller
            .text,
        '3',
      );

      await tester.tap(
        find.byKey(
          const ValueKey<String>('builtin-reset-maxParallelToolCalls'),
        ),
      );
      await tester.pumpAndSettle();
      final reset = client.sent
          .where((call) => call.$1 == 'plugin.saveBuiltinConfig')
          .last;
      expect(reset.$2['expectedRevision'], 1);
      expect(reset.$2['ops'], [
        {
          'path': ['maxParallelToolCalls'],
          'reset': true,
        },
      ]);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).last)
            .controller
            .text,
        '10',
      );
    });

    testWidgets('Shell：两个数值字段与各自默认值', (tester) async {
      final client = _PluginClient(builtinGroups: [_shellGroup()]);
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-config-open-shell')),
      );
      await tester.pumpAndSettle();
      expect(find.text('命令超时（毫秒）'), findsWidgets);
      expect(find.text('单流输出上限（字节）'), findsWidgets);
      expect(find.textContaining('默认 120000'), findsOneWidget);
      expect(find.textContaining('默认 64000'), findsOneWidget);
      expect(find.byType(TextFormField), findsNWidgets(2));
    });

    testWidgets('Subagent：层级与容量一起保存到同一个 expectedRevision', (tester) async {
      final client = _PluginClient(builtinGroups: [_subagentGroup()]);
      final app = await _app(client);
      _useTallView(tester);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-config-open-subagent')),
      );
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.at(0), '2');
      await tester.pump();
      await tester.enterText(fields.at(1), '4');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('builtin-save')));
      await tester.pumpAndSettle();

      final save = client.sent
          .where((call) => call.$1 == 'plugin.saveBuiltinConfig')
          .single;
      expect(save.$2['sectionId'], 'limits');
      expect(save.$2['expectedRevision'], 0);
      expect(save.$2['ops'], [
        {
          'path': ['maxDepth'],
          'value': 2,
        },
        {
          'path': ['maxActiveSubagents'],
          'value': 4,
        },
      ]);
    });

    testWidgets('Subagent：开启模型选择必须先授权模型，再保存三字段', (tester) async {
      final client = _PluginClient(
        builtinGroups: [_subagentGroup()],
        modelCatalogReplies: [_modelCatalogReply()],
      );
      final app = await _app(client);
      await app.refreshModelCatalog();
      _useTallView(tester);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-config-open-subagent')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('builtin-toggle-models-enabled')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('builtin-save')));
      await tester.pumpAndSettle();
      expect(find.text('开启前请至少选择一个模型'), findsOneWidget);
      expect(
        client.sent.where((call) => call.$1 == 'plugin.saveBuiltinConfig'),
        isEmpty,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('builtin-models-allowedModels')),
      );
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek Chat'), findsOneWidget);
      await tester.tap(find.text('DeepSeek Chat'));
      await tester.tap(find.text('DeepSeek Reasoner'));
      await tester.tap(
        find.byKey(const ValueKey<String>('allowed-models-done')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('builtin-model-defaultModel')),
      );
      await tester.pumpAndSettle();
      expect(find.text('与父 Agent 相同'), findsOneWidget);
      await tester.tap(find.text('DeepSeek Chat'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('builtin-save')));
      await tester.pumpAndSettle();
      final save = client.sent
          .where((call) => call.$1 == 'plugin.saveBuiltinConfig')
          .single;
      expect(save.$2['sectionId'], 'models');
      expect(save.$2['expectedRevision'], 0);
      final ops = (save.$2['ops']! as List).cast<Map>();
      expect(ops.length, 3);
      expect(ops[0], {
        'path': ['enabled'],
        'value': true,
      });
      expect(ops[1], {
        'path': ['defaultModel'],
        'value': {'provider': 'deepseek', 'model': 'deepseek-chat'},
      });
      expect(ops[2], {
        'path': ['allowedModels'],
        'value': [
          {'provider': 'deepseek', 'model': 'deepseek-chat'},
          {'provider': 'deepseek', 'model': 'deepseek-reasoner'},
        ],
      });
    });

    testWidgets('模型目录读不到 → 重试后才出现候选', (tester) async {
      final client = _PluginClient(
        builtinGroups: [_subagentGroup()],
        modelCatalogReplies: [
          <String, Object?>{'available': false},
          _modelCatalogReply(),
        ],
      );
      final app = await _app(client);
      _useTallView(tester);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-config-open-subagent')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('builtin-model-defaultModel')),
      );
      await tester.pumpAndSettle();
      expect(find.text('模型目录还没读到'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('model-catalog-retry')),
      );
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek Chat'), findsOneWidget);
    });

    testWidgets('settings/conflict：宿主原话原样显示并重读', (tester) async {
      const message = '设置已在其他位置更新。请放弃修改后重试。';
      final client = _PluginClient(
        builtinGroups: [_agentLoopGroup()],
        conflictMessage: message,
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-config-open-agent-loop')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '4');
      await tester.tap(find.byKey(const ValueKey<String>('builtin-save')));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(
        client.sent.where((call) => call.$1 == 'plugin.builtinConfigs').length,
        greaterThanOrEqualTo(2),
        reason: '冲突后会重读一次拿新 revision',
      );
    });
  });

  group('bundle 详情与安装', () {
    testWidgets('包里的行级开关仍走 plugin.setEnabled；卸载在详情里', (tester) async {
      final client = _PluginClient(
        rows: <Map<String, Object?>>[
          <String, Object?>{
            'entryId': 'entry-a',
            'moduleName': '@acme/demo-mod',
            'enabled': true,
            'fiberPhase': 'active',
            'patchId': 'patch-a',
          },
        ],
        bundles: <Map<String, Object?>>[
          <String, Object?>{
            'name': '@acme/demo',
            'version': '1.0.0',
            'installed': true,
            'enabled': true,
            'official': false,
            'optional': false,
            'rows': <Object?>[
              <String, Object?>{
                'rowId': 'demo',
                'moduleName': '@acme/demo-mod',
                'entryId': 'entry-a',
              },
            ],
          },
        ],
        jobStatuses: const [
          {
            'requestId': 'job',
            'status': 'done',
            'kind': 'remove',
            'result': {'application': 'applied'},
          },
        ],
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-bundle-open-@acme/demo')),
      );
      await tester.pumpAndSettle();
      expect(find.text('包级开关'), findsOneWidget);
      expect(find.text('@acme/demo-mod'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-switch-entry-a')),
      );
      await tester.pumpAndSettle();
      final toggles = client.sent.where(
        (call) => call.$1 == 'plugin.setEnabled',
      );
      expect(toggles.single.$2, {'id': 'entry-a', 'enabled': false});

      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-remove-@acme/demo')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-remove-confirm')),
      );
      await tester.pump();
      await tester.pump();
      final removed = client.sent.where((call) => call.$1 == 'plugin.remove');
      expect(removed.single.$2, {'name': '@acme/demo'});
    });

    testWidgets('安装：确认后发 {spec}，轮询到 done 显示结论并重读', (tester) async {
      final client = _PluginClient(
        jobStatuses: const [
          {
            'requestId': 'job',
            'status': 'running',
            'kind': 'install',
            'phase': 'installing',
          },
          {
            'requestId': 'job',
            'status': 'done',
            'kind': 'install',
            'result': {
              'application': 'applied',
              'bundle': '@acme/demo',
              'version': '1.2.3',
            },
          },
        ],
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('安装插件'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '@acme/demo');
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-install-confirm')),
      );
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('正在跑 pnpm'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('完成（已生效）'), findsOneWidget);
      expect(
        client.sent.where((call) => call.$1 == 'plugin.install').single.$2,
        {'spec': '@acme/demo'},
      );
    });

    testWidgets('官方 bundle 开关按包名发请求并回读真值', (tester) async {
      final client = _PluginClient(
        bundles: <Map<String, Object?>>[
          <String, Object?>{
            'name': 'dsh-official',
            'enabled': true,
            'official': true,
            'optional': true,
            'installed': false,
          },
        ],
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-bundle-switch-dsh-official')),
      );
      await tester.pumpAndSettle();
      final toggle = client.sent
          .where((call) => call.$1 == 'plugin.setBundleEnabled')
          .single;
      expect(toggle.$2, {'name': 'dsh-official', 'enabled': false});
      expect(client.bundles.single['enabled'], isFalse);
      expect(
        find.byKey(const ValueKey<String>('plugin-bundle-switch-dsh-official')),
        findsNothing,
        reason: '停用后已不在折叠组里露出的已启用项中',
      );
    });

    testWidgets('只读行开关禁点；removable=false 的包仍能发起卸载', (tester) async {
      final client = _PluginClient(
        rows: <Map<String, Object?>>[
          <String, Object?>{
            'entryId': 'entry-b',
            'moduleName': '@acme/ro',
            'enabled': true,
            'fiberPhase': 'active',
            'readOnlyReason': 'management-required',
          },
        ],
        bundles: <Map<String, Object?>>[
          <String, Object?>{
            'name': '@acme/demo',
            'version': '1.0.0',
            'installed': true,
            'enabled': true,
            'official': false,
            'optional': false,
            'removable': false,
            'rows': <Object?>[
              <String, Object?>{
                'rowId': 'ro',
                'moduleName': '@acme/ro',
                'entryId': 'entry-b',
              },
            ],
          },
        ],
        jobStatuses: const [
          {
            'requestId': 'job',
            'status': 'done',
            'kind': 'remove',
            'result': {'application': 'applied'},
          },
        ],
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-bundle-open-@acme/demo')),
      );
      await tester.pumpAndSettle();

      expect(find.text('只能在电脑上改'), findsOneWidget);
      final roSwitch = tester.widget<DshSwitch>(
        find.byKey(const ValueKey<String>('plugin-switch-entry-b')),
      );
      expect(roSwitch.enabled, isFalse, reason: '没有 patchId 的行不该可点');

      final remove = find.byKey(
        const ValueKey<String>('plugin-remove-@acme/demo'),
      );
      expect(remove, findsOneWidget, reason: 'removable=false 不预筛卸载按钮');
      await tester.ensureVisible(remove);
      await tester.pumpAndSettle();
      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-remove-confirm')),
      );
      await tester.pump();
      await tester.pump();
      final removed = client.sent.where((call) => call.$1 == 'plugin.remove');
      expect(removed.single.$2, {'name': '@acme/demo'});
    });

    testWidgets('宿主回 overridden ⇒ 那一行按宿主说的保持原状，并说清原因', (tester) async {
      final client = _PluginClient(
        rows: <Map<String, Object?>>[
          <String, Object?>{
            'entryId': 'entry-a',
            'moduleName': '@acme/demo-mod',
            'enabled': true,
            'fiberPhase': 'active',
            'patchId': 'patch-a',
          },
        ],
        bundles: <Map<String, Object?>>[
          <String, Object?>{
            'name': '@acme/demo',
            'installed': true,
            'enabled': true,
            'official': false,
            'optional': false,
            'rows': <Object?>[
              <String, Object?>{
                'rowId': 'demo',
                'moduleName': '@acme/demo-mod',
                'entryId': 'entry-a',
              },
            ],
          },
        ],
        toggleResult: const {
          'name': '@acme/demo-mod',
          'enabled': true,
          'application': 'overridden',
        },
      );
      final app = await _app(client);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-bundle-open-@acme/demo')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-switch-entry-a')),
      );
      await tester.pumpAndSettle();

      expect(app.pluginCenter.plugins.single.enabled, isTrue);
      expect(find.textContaining('被更高优先级的配置盖住了'), findsOneWidget);
    });
  });
}
