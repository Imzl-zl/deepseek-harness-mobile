/// 事件 → 领域模型的投影（唯一一处）。
///
/// ## 为什么只有一处
///
/// DSH 的事件是 `{type, seq, time, data}`（`core/` 只认识这个形状，不认识 `type` 的语义）。
/// "哪种 `type` 渲染成什么"如果不收在一处，就会**每屏各认识一遍** ——
/// 而同一个 `tool/call` 在对话页与轨迹页显示成两种东西，是必然结果。
///
/// ## 它认识什么、不认识什么
///
/// - **认识**：DSH 会话事件的 `type` 分类（`user/message` / `assistant/message` /
///   `tool/call` / `tool/result` / `approval/asked` / `approval/decided`）。
/// - **不认识**：`itemId` 的推导规则（那是 `core/items.dart` 的事）、
///   帧与封箱（那是 `core/` 的事）。
///
/// 也就是说：**本文件只做"读事件内容"，不做"算身份"**。
library;

import 'dart:convert';

import '../core/event_fields.dart';
import '../model/changed_path.dart';
import '../model/chat_item.dart';
import '../model/diff.dart' show diffStatOfTexts;
import '../model/interaction.dart';
import '../model/tool_view.dart';

/// `ask_user_question` 的工具名（DSH：
/// `packages/interaction/user-questions/src/projection.ts:28` 的 `ASK_USER_QUESTION_TOOL`）。
const String askUserQuestionTool = 'ask_user_question';

/// 计划审查那次工具调用的名字（DSH：`packages/plan/plan-mode/src/index.ts:64`
/// 的 `EXIT_PLAN_MODE`）。
///
/// **计划卡来自这次 `tool/call`**：它的参数里带着整份计划（`plan: {type:'string'}`
/// 必填，`:283-284`），而 `presentCall` 又把它当正文展示（`:364-369`）。
/// 提问通道里那条 `ask()` 的选项与标签**不会**到手机（见 `interaction.dart` 的
/// `kPlanApproveMark`），所以卡的正文只能从这里取。
const String exitPlanModeTool = 'exit_plan_mode';

/// 计划正文里第一个 markdown 标题（`# ` 或 `## `……）。
///
/// 与宿主的 `firstHeading` 同一条读法（`plan-mode/src/index.ts:86-95`：取第一行
/// 以 1–6 个 `#` 开头的标题的正文）。取不到就 `null` —— 调用方退回一句固定的标题，
/// 不从正文里截前 20 个字冒充标题。
String? firstHeadingOf(String markdown) {
  for (final line in markdown.split('\n')) {
    final match = RegExp(r'^#{1,6}\s+(\S.*)$').firstMatch(line.trim());
    if (match != null) {
      final heading = match.group(1)!.trim();
      if (heading.isNotEmpty) return heading;
    }
  }
  return null;
}

/// 系统提示词那一行的标签（DSH `locale.ts:116` 的 `message.systemPrompt`）。
const String kSystemPromptLabel = '系统提示词';

/// 上下文注入行的标题（DSH `ui-chat/src/client/locale.ts:126` 的
/// `message.contextInjection` = `上下文注入`）。
///
/// **它不是**生产者那个标签：标题说"这是注入"，生产者（`runtime-context`
/// 之类）渲染在标题后面的分隔点之后（`ContextInjectionRow.tsx:57,63-69`）。
const String kContextInjectionLabel = '上下文注入';

/// 「唤醒新一轮的非人消息」的标题（DSH `turn-trigger` 的一行标题）。
///
/// 逐条照 `ui-chat/src/client/chat/turn-trigger.ts:29-70` 的 kind → locale key
/// 与 `locale.ts:53-63` 的 zh 值。**这是"谁触发了这一轮"**，与
/// [kContextInjectionLabel]（"有东西被注入进上下文"）是两种节点：
///
/// - 唤醒一轮（`inbox-next-turn` 的 claim）→ `turn-trigger`，用这张表；
/// - 只是注入（运行时上下文 / 技能目录…）→ `context`，用「上下文注入」。
///
/// 唤醒通知的图标（DSH `TurnTriggerNodeView.tsx:15-26` 的 `TRIGGER_ICONS`）。
///
/// 名字是我们图标集里的（`theme/dsh_icons.dart`），对应关系与 DSH 同一张表：
/// `subagent` / `team` → 预设图标、`agent` → 纸飞机、`job` → 队列、
/// `schedule` → 时钟、`webhook` → 地球、`github` → 分支、`plugin` → 插件。
String turnTriggerIcon(String? kind) => switch (kind) {
  'goal' => 'goal',
  'agent-message' => 'paperPlane',
  'team-message' => 'agentPreset',
  'subagent-settled' => 'agentPreset',
  'webhook' => 'globe',
  'schedule' => 'clock',
  'tool-jobs' => 'queue',
  'cordis-host-runner' => 'cordisPlugin',
  _ => 'contextInjection',
};

/// 唤醒通知展开后的那句说明（DSH `locale.ts:63` 的 `message.trigger.explanation`）。
const String kTurnTriggerExplanation = '这条通知触发了本轮回复。';

/// 表外 kind 走 DSH 的默认（`message.trigger.request` = 「收到执行请求」）。
String turnTriggerTitle(String? kind) => switch (kind) {
  'goal' => '继续执行目标',
  'agent-message' => '收到任务消息',
  'team-message' => '收到团队消息',
  'subagent-settled' => '子任务状态更新',
  'webhook' => '收到外部事件',
  'schedule' => '自动化任务',
  'tool-jobs' => '后台任务状态更新',
  'cordis-host-runner' => '插件状态更新',
  _ => '收到执行请求',
};

/// 工具名缺失时的占位（DSH 同处是空串 `''`；空串在卡片上什么也不说，
/// 而"这是个工具但不知道是哪个"本身是信息，所以给一个明说的占位）。
const String kUnknownToolName = '工具';

/// 命令名缺失时的占位（DSH 同处是 `t('command.title')`，即"命令"）。
///
/// 出现在"历史翻页只落到 `command/done`"那种窗口外情况 —— 那时名字只在
/// 窗口外的 `command/run` 上。留一个明说的占位，不编一个 `/xxx`。
const String kUnknownCommandName = '命令';

/// 命令运行中的摘要（DSH 的 `t('command.running')`）。
const String kCommandRunningSummary = '正在执行…';

/// 把一条 DSH 会话事件投影成界面条目。
///
/// [seq] 是帧头带来的会话修订号（`ev` 帧的 `seq`）；事件自带的 `seq` 以那个为准
/// （两者在正常路径上相同，帧头那个是兜底）。
///
/// [steering] 标记这是一条插话消息（判据在 `AppModel` 的收件箱追踪里，
/// 与 DSH Web 的 `SteeringHistory` 同源）—— 投影层自己是纯函数，
/// 不认识跨事件的状态。
///
/// [previous] 是**同一个 itemId 上已有的条目**（upsert 的前一个值）。
/// 它的存在是因为 DSH 的 `tool/result` **不重复携带工具名与参数**（真日志实测：
/// 结果消息只有 `{role, source, toolCallId, content, isError, id}`），
/// 而名字与参数在 `tool/call` 上。DSH Web 的同一步是
/// `conversation-nodes/tool.ts:100-118` 的 `rootResult(match, previous)`：
/// `name: previous?.name ?? ''`、`args: previous?.args`、`call: {name, argsRaw}` ——
/// 一轮已收录条目的统计（调用方按 seq 区间数好给进来）。
///
/// **为什么是一个带默认值的类而不是 record**：record 的每个字段都必须到齐，
/// 于是每个只关心"消息数"的调用点都得写全 5 个字段（第一版就这么被测试
/// 编译错误逼回头）。这里只有 `messages`/`tools`/`subagents` 有语义上的
/// "0"（该轮没有），`usage`/`text` 缺省就是"没有"。
class TurnStats {
  const TurnStats({
    this.messages = 0,
    this.tools = 0,
    this.subagents = 0,
    this.usage,
    this.text = '',
  });

  /// 该轮带回复的助手消息条数。
  final int messages;

  /// 该轮的工具调用次数（不含子智能体委派）。
  final int tools;

  /// 该轮的子智能体委派次数。
  final int subagents;

  /// 该轮的 token 用量（该轮各条 `assistant/message.usage` 相加）。
  final TurnTokenUsage? usage;

  /// 该轮助手回复的正文（多步按 seq 顺序拼）—— 「复制」要复制它。
  final String text;
}

/// **结果继承调用**。没有这一层继承，`tool/result` 一到达就把卡片上的
/// `read` 覆盖成"工具"、把参数行覆盖成 JSON 键名（2026-10-19 真机复现）。
///
/// [turnStats] 只被 `turn/end` 用（一轮的过程摘要）：该轮已收录的条目
/// **计数**（消息 / 工具 / 子智能体）。**它不由投影层自己推** ——
/// 投影层是纯函数，不认识"哪些条目属于这一轮"（那要读条目表）。
/// 调用方（`AppModel`）按 seq 区间数好给进来；给不了就留 0，
/// 与"拿不到就不显示"同一条纪律（0 项在 [TurnProcessItem.statsWith] 里不列）。
///
/// **用时不在这一层算**（2026-10-22 起）：每一轮 / 每一步的起止由电脑侧
/// 折进 `trajectory` 投影下发，手机只读（`model/trajectory.dart`）。
///
/// **未知类型不丢**：返回 [OtherItem]，而不是 `null`。
/// 丢掉会让"事件总数与条目数对不上"这类问题无从排查，而 DSH 的事件类型会随上游增加。
ChatProjection projectEvent({
  /// 这条事件的条目身份（`SessionEvent.itemId`）。
  ///
  /// **由解码边界算好一次**（`core/items.dart` 的 `itemIdOf`，wire 侧调用时用
  /// `kWireEventIdReaders`）。投影只**消费**身份、不再推一遍：推两遍就有两个答案，
  /// 而"同一条事件两条路径给出不同 id"是本仓最贵的一类 bug（2026-10-25 计划卡
  /// 静默消失就是同一个病）。缺身份在解码处就抛，不在这里兜。
  required String itemId,
  required String type,
  required int seq,
  required Object? data,
  int time = 0,
  bool steering = false,

  /// 这条**非人**消息唤醒了新一轮（DSH `turn-trigger` 节点）。
  /// 判据在 `AppModel` 的收件箱追踪（`inbox-next-turn` 的 claim）——
  /// 投影层是纯函数，不认识跨事件状态。
  bool waking = false,
  ChatItem? previous,
  TurnStats? turnStats,

  /// 这条事件属于第几轮（调用方按"事件自带的 `data.turn`，否则最近一次
  /// `turn/start`"算好）。**只有轮次边界条目真的需要它**：
  /// `turn/start` 落的记账条目靠它把"这一组是第几轮"钉住
  /// （`docs/subsystems/turn-groups.md` 的分组算法）。
  int? turn,

  /// 事件载荷的读法（端口在 `core/event_fields.dart`，实现在 `wire/event_fields.dart`）。
  ///
  /// 这一层**不读线上字段名**：`data` 原样进来，交给它解。
  required EventFields fields,
}) {
  if (isMessageEvent(type)) {
    // 载荷解一次，后面只消费解好的块表（正文 / 思考 / 附件数 / 用量）。
    final payload = fields.message(type, data);
    final messageText = textOfContent(payload.blocks);
    final messageReasoning = type == 'assistant/message'
        ? reasoningOf(payload.blocks)
        : '';
    // **"谁说的话"由 `source.kind` 决定，不是事件类型**（2026-10-20 真机 + 真日志）。
    //
    // DSH 把运行时上下文、技能目录、时间快照都记成 `user/message`：
    //
    // ```json
    // {"type":"user/message","seq":9,"data":{"content":[...],
    //   "source":{"kind":"runtime-context","form":"snapshot",...}}}
    // ```
    //
    // 而 DSH Web 的判据是 `source.kind !== 'user'` ⇒ **上下文节点**
    // （`ui-chat/src/client/conversation-nodes/message.ts:79`），渲染成
    // `ContextInjectionRow` 那种折叠行，不是用户气泡。手机上照抄这一条：
    // 否则一段"Current runtime context…"会冒充用户说过的话（真机上就是这样，
    // 一条会话里冒出三条"用户消息"）。
    //
    // **缺 `source` 时按用户消息处理**（`source.kind == null`）：那是 v3 时代的形状，
    // 把它当上下文会**藏掉真人说的话** —— 两个方向的错法里，这一边更坏。
    final contextKind = type == 'user/message' ? fields.sourceKind(data) : null;
    final isContext = contextKind != null && contextKind != 'user';
    // **一步"只有思考/工具、没有正文"的助手消息 → 过程行**，不画助手头。
    //
    // 一个 turn 会落每个 step 一条 `assistant/message`（真机日志：第 1 步
    // `reasoning + tool-call`、第 2 步 `reasoning + text`）。主流与 DSH 都只把
    // **带正文**的那条渲染成助手消息（`hasAssistantReplyContent`，
    // `ui-chat/src/client/contract/assistant-content.ts:9-15`），中间的思考是过程
    // （`ChatNodeSeat.tsx:78-83` 的 `processMember`）—— 与工具卡同级、随轮组收起。
    // 不改的话屏幕上会出现好几个「助手」头像（用户当场指出）。
    if (type == 'assistant/message' && messageText.trim().isEmpty) {
      if (messageReasoning.isEmpty) {
        return const ChatProjection.skip('只有工具调用的助手步：没有正文也没有思考');
      }
      return ChatProjection.item(
        ReasoningItem(
          itemId: itemId,
          seq: seq,
          updatedAt: time,
          turn: turn,
          text: messageReasoning,
          usage: payload.usage,
        ),
      );
    }
    return ChatProjection.item(
      MessageItem(
        itemId: itemId,
        seq: seq,
        updatedAt: time,
        turn: turn,
        role: isContext ? MessageRole.system : roleOfEvent(type),
        text: messageText,
        attachmentCount: attachmentCountOf(payload.blocks),
        images: imageRefsOf(payload.blocks),
        steering: steering,
        reasoning: messageReasoning,
        usage: payload.usage,
        // 系统 / 上下文注入行的**标题**（DSH 的 `system-prompt` 与 `context`
        // 两个节点各有一个标题行，见 `register-node-renderers.ts:45,49`）。
        // 用户与助手消息没有它（它们有头像与名字）。
        // **唤醒新一轮的通知有自己的标题**（DSH `turn-trigger`）：
        // 「子任务状态更新」/「收到任务消息」…，而不是笼统的「上下文注入」。
        systemLabel: type == 'system/message'
            ? kSystemPromptLabel
            : type == 'developer/message'
            ? kContextInjectionLabel
            : isContext
            ? (waking ? turnTriggerTitle(contextKind) : kContextInjectionLabel)
            : null,
        // 上下文行的**生产者**（`runtime-context` / `skill-catalog` / …），
        // 渲染在标题后面那个分隔点之后（DSH `ContextInjectionRow.tsx:63-69`）。
        // **唤醒通知没有这一段**：DSH 的 `TurnTriggerNodeView` 只画
        // 标题 + 时间 + 箭头（`TurnTriggerNodeView.tsx:39-42`）。
        systemHint: isContext
            ? (waking ? null : fields.sourceKind(data) ?? '上下文')
            : type == 'developer/message'
            ? fields.sourceKind(data) ?? '上下文'
            : null,
        // 唤醒通知：展开后多一句「这条通知触发了本轮回复。」（DSH
        // `TurnTriggerNodeView.tsx:44-47`），图标按 kind 换
        // （`TurnTriggerNodeView.tsx:15-26`）。
        trigger: isContext && waking,
        systemIcon: isContext && waking ? turnTriggerIcon(contextKind) : null,
      ),
    );
  }

  if (type == 'tool/call') {
    // **名字与参数都从解码层来**：`arguments` 是 JSON 字符串这件事只在
    // `wire/events.dart` 里被断言一次（2026-10-25 之前这里按对象读，
    // 计划卡因此静默消失，见 `readToolCall` 的头注）。
    final call = fields.toolCall(data);
    return ChatProjection.item(
      ToolCallItem(
        itemId: itemId,
        seq: seq,
        updatedAt: time,
        turn: turn,
        name: call?.name ?? kUnknownToolName,
        status: ToolCallStatus.running,
        // **参数行按 DSH 的 `deriveSummary` 推**，不是把载荷摊平：
        // 真日志里 `tool/call` 的 data 是 `{turn, step, callId, name, arguments}`，
        // 而 `arguments` 才是参数（JSON 字符串）。摊平 data 得到的是
        // `turn, step, callId, name, arguments` 这种键名清单（2026-10-19 真机复现）。
        summary: call == null
            ? ''
            : toolArgumentsSummary(
                name: call.name ?? '',
                arguments: call.argumentsRaw,
              ),
        // **"这一轮改了哪些文件"在这里抽出来**（右侧「文件」面板用）。
        //
        // 只留一个路径字符串，不留 `arguments` —— `write` 的参数里是
        // **整个文件内容**，挂在条目上等于把会话里写过的每个文件再存一份。
        // 判据照 DSH 的 `mutationPath`
        // （`ui-deliverables/src/client/turn-deliverables.ts:61-77`）。
        changedPath: call == null
            ? null
            : changedPathOf(
                name: call.name ?? '',
                argumentsJson: call.argumentsRaw,
              ),
        // **运行中就先按参数显示 `+N −M`**：桌面同样不等结果
        // （`diff-card-model.ts:110` 的 `if (!('kind' in block)) return { card: { diffs: [intended.diff] } }`）。
        // 参数里是整个文件内容，而这里只抽出一条 record（两个 int），
        // 不把 `arguments` 留在条目上 —— 理由同上面 `changedPath` 那一段。
        diffStat: call == null
            ? null
            : intendedDiffStatOf(
                name: call.name ?? '',
                argumentsJson: call.argumentsRaw,
              ),
      ),
    );
  }

  if (type == 'tool/result') {
    // 结果与调用**共用同一个 itemId**（靠 `toolCallId` 配对，契约 §5.2），
    // 所以它到达时是"更新已有条目"，而不是新增一条。
    //
    // 载荷**解一次**：结果消息自带的名字与正文都从同一份解好的值里取
    // （`message` 在哪、`content` 怎么解都归端口）。
    final resultMessage = fields.message('tool/result', data);
    // **继承调用那一半**（DSH `conversation-nodes/tool.ts:100-118` 的
    // `rootResult(match, previous)`）：真日志里结果消息不带 `name` 与参数，
    // 它们只在 `tool/call` 上。不继承就会把卡片上已经写好的名字与参数
    // 覆盖成"工具"和 JSON 键名（2026-10-19 真机复现，见决策笔记）。
    final call = previous is ToolCallItem ? previous : null;
    // **冷启动时 `previous` 不在**：同一个 itemId 上一条 `tool/call` 已被结果覆盖，
    // 而结果载荷里没有名字与参数。盘上存的是**合并载荷**（`StoreItemPersister`
    // 的 `_mergedPayload`），`name` / `arguments` 还在 —— 从它读回来，
    // 否则重启后整行只剩「工具」（2026-11-04 真机，库里 200 条 result / 0 条 call）。
    final stored = fields.mergedToolCall(data);
    final storedName = stored?.name;
    final storedArgs = stored?.argumentsRaw ?? '';
    // 结果自己带 name 时照它（部分适配器会写）；否则用调用的名字。
    final name =
        resultMessage.name ?? call?.name ?? storedName ?? kUnknownToolName;
    // **失败**是三条判据共用的事实（状态、路径、行数），只解一次。
    final failed = fields.isToolError(data);
    // **专用视图**（bash / read / edit|write）从解好的 meta 判（DSH 的
    // `presentationMeta`，形状见 `model/tool_view.dart` 的文件头）。
    // 其余工具 / 形状不认识 ⇒ `null`，走通用卡。
    final view = toolResultViewOf(
      name: name,
      meta: fields.toolMeta(data),
      text: textOfContent(resultMessage.blocks),
    );
    return ChatProjection.item(
      ToolCallItem(
        itemId: itemId,
        seq: seq,
        updatedAt: time,
        turn: turn,
        name: name,
        status: failed ? ToolCallStatus.failed : ToolCallStatus.completed,
        // **参数摘要只用调用的那一份**：结果里没有参数，而把结果消息
        // 摊平只会得到 `role, source, toolCallId, conten…` 这种键名清单。
        // 冷启动时调用那一半从**合并载荷**读回来（见上面 `storedArgs`）；
        // 都没有就留空，不编一个（DSH 同处：`call: previous == null ? null : …`）。
        summary:
            call?.summary ??
            (storedName == null && storedArgs.isEmpty
                ? ''
                : toolArgumentsSummary(
                    name: storedName ?? name,
                    arguments: storedArgs,
                  )),
        // **结果正文进明细**：工具到底返回了什么，展开才看得见
        // （`ToolCard` 的 `.tool-body` 一直是支持的，只是投影从不填）。
        detail: toolOutputOf(resultMessage),
        view: view,
        images: imageRefsOf(resultMessage.blocks),
        // 右上角那个 `+N −M`：判据照 DSH 的 `diffCardModel`
        // （`ui-tool/src/client/tool/models/diff-card-model.ts:102-118`），顺序不能换：
        //
        // 1. **失败的结果不算改动**（`:112` 的 `if (block.isError) return null`）；
        // 2. 有**应用后**的 hunks ⇒ 用它们折（那是真值）；
        // 3. hunks 为空 ⇒ **只有 `write` 回退到调用参数**（`:113-116`）：创建 /
        //    内容相同的覆盖时宿主给的就是空 `diffs`
        //    （`packages/fs/tool-fs/src/write.ts:103-110` 的 `before === null`）。
        //    从前这里第 3 条缺席，于是 `write` 创建文件算成 `+0 −0` ——
        //    真机上看起来像"一个字节都没改"（2026-11-15 用户反馈）。
        // Note: 为什么必须有这条回退、以及"手机不画整份正文"的取舍 ——
        // 见 `.agents/notes/implemented/2026-11-15-usage-scan-budget-and-diffstat.md`
        diffStat: failed
            ? null
            : view is DiffResultView && view.hunks.isNotEmpty
            ? (added: view.added, removed: view.removed)
            : name == 'write'
            ? call?.diffStat ??
                  intendedDiffStatOf(name: 'write', argumentsJson: storedArgs)
            // 没有专用卡的工具（`apply_patch` / 老形状）：按结果自带的 hunks 折。
            : diffStatOf(fields.diffHunks(data)),
        // **改动的路径必须从调用继承**：结果载荷里没有路径字段
        // （真日志只有 `role / source / toolCallId / content / isError / id`），
        // 而它到达时**覆盖同一个 itemId** —— 不继承的话，"这一轮改了哪些文件"
        // 在结果到达的那一刻全部消失（右侧文件面板与正文提及词表都会空）。
        //
        // 桌面同一步：`rootResult(match, previous)`（`tool.ts:100-118`）+
        // 产出路径取"成功调用的记录目标 / 老结果退回参数拼写"
        // （`ui-deliverables/src/client/turn-deliverables.ts:119-124,132-137`）。
        // **失败的结果不算产出**（同一句："failed results contribute nothing"）。
        //
        // 手机保留**参数拼写**而不是 `meta.path` 的绝对路径：模型在正文里引用的
        // 就是参数那一串，而 `file.read` 按会话 scope 解析相对路径 ——
        // 换成绝对路径反而要在手机侧再做一次映射（桌面的 `argumentPath` 别名）。
        //
        // Note: 为什么必须继承、"失败不算产出"、词表为什么按轮且只给收口正文 ——
        // 见 `.agents/notes/implemented/2026-10-26-file-mentions-and-open-file.md`
        changedPath: failed
            ? null
            : call?.changedPath ??
                  (storedName == null && storedArgs.isEmpty
                      ? null
                      : changedPathOf(
                          name: storedName ?? name,
                          argumentsJson: storedArgs,
                        )),
      ),
    );
  }

  if (type == 'approval/asked') {
    // 与接管卡同一个读者（`EventFields.approvalAsked`）：有 reason 照它说，
    // 否则"工具 X 请求越权执行"。两处各写一份必然漂移。
    // 载荷解不出来（缺 `id` = 形状错）时仍画一行通用文案 —— 与工具卡在
    // `toolCall` 为 `null` 时的处理同一档，不静默丢事件。
    final asked = fields.approvalAsked(data);
    final toolName = asked?.toolName ?? '工具';
    return ChatProjection.item(
      ApprovalItem(
        itemId: itemId,
        seq: seq,
        updatedAt: time,
        turn: turn,
        title: asked?.reason ?? '工具 $toolName 请求越权执行',
        decided: false,
      ),
    );
  }

  if (type == 'approval/decided') {
    // **DSH 的 decided 只带 `{id, outcome}`**（`user-approval/src/types.ts:55-58`），
    // 没有工具名 —— 标题是常量，「已决定」由 `decision` 表达。
    final decided = fields.approvalDecided(data);
    return ChatProjection.item(
      ApprovalItem(
        itemId: itemId,
        seq: seq,
        updatedAt: time,
        turn: turn,
        title: '审批',
        decided: true,
        decision: decided?.outcome,
      ),
    );
  }

  if (type == 'command/run') {
    // 命令开始。DSH 的 `command/run` 载荷是
    // `{commandId, name, args?, source}`（`commands/src/types.ts:105`；
    // 真日志实测：`goal` / `/compact`）。
    // **状态是 running**：结果要等 `command/done`（同一 itemId 覆盖）。
    final run = fields.commandRun(data);
    final name = run?.name;
    final args = run?.args;
    return ChatProjection.item(
      CommandItem(
        itemId: itemId,
        seq: seq,
        updatedAt: time,
        turn: turn,
        name: name == null || name.isEmpty ? kUnknownCommandName : '/$name',
        status: ToolCallStatus.running,
        // 摘要带参数（DSH 的卡片标题只有命令名，参数行进摘要）——
        // 参数可能很长（`/goal <一大段>`），截断由 UI 的 ellipsis 负责。
        summary: args == null || args.trim().isEmpty
            ? kCommandRunningSummary
            : args.trim(),
      ),
    );
  }

  if (type == 'command/done') {
    // 结果。DSH 的 `command/done` 载荷是 `{commandId, kind, text?, sourceEventSeq?}`
    // （`commands/src/types.ts:112-117`），`kind` 是封闭二值
    // `success` / `error`（真日志实测）。
    // **与 run 共用 itemId**（`c:$commandId`，见 `core/items.dart`）——
    // 所以它到达时是"更新已有条目"，不是新增一条。
    final call = previous is CommandItem ? previous : null;
    final done = fields.commandDone(data);
    final kind = done?.kind;
    final text = done?.text;
    return ChatProjection.item(
      CommandItem(
        itemId: itemId,
        seq: seq,
        updatedAt: time,
        turn: turn,
        // 名字从 run 继承：`command/done` **不带 name**（真日志实测）。
        // 历史翻页可能只落到 done（run 在窗口外）—— 那时留"命令"，
        // 不编一个（DSH 同处：`node.name ?? t('command.title')`）。
        name: call?.name ?? kUnknownCommandName,
        status: kind == 'error'
            ? ToolCallStatus.failed
            : ToolCallStatus.completed,
        // 摘要是结果文本的**第一行**（DSH 的 `GenericCommandCard` 把整段
        // text 当 summary，而那是宽屏；手机上摘要只能一行）。
        // 复用工具摘要那一个截断上限（120）—— 同一行文字，同一尺度。
        summary: text == null ? '' : _firstLine(text, 120),
        // 明细是全文 —— 多行时才看得见（DSH 只对含换行的文本给展开）。
        detail: text ?? '',
      ),
    );
  }

  if (type == 'llm/retry') {
    // 一次计划好的重试。形状见 `model/chat_item.dart` 的 `ModelRetryItem`
    // 文档（真日志实测：`retryId` / `turn` / `step` / `retry` /
    // `maxRetries` / `delayMs` / `failure:{message, code}`）。
    final attempt = fields.retry(data);
    return ChatProjection.item(
      ModelRetryItem(
        itemId: itemId,
        seq: seq,
        updatedAt: time,
        turn: turn,
        retry: attempt.retry ?? 0,
        maxRetries: attempt.maxRetries ?? 0,
        message: attempt.failureMessage ?? '',
        code: attempt.failureCode,
        // `delayMs` 可能是小数（真日志：`1737.516418390792`）——
        // 只用来显示"多久后重试"，取整即可。
        delayMs: attempt.delayMs ?? 0,
      ),
    );
  }

  if (type == 'llm/retry-started') {
    // 这次重试真的跑起来了。**与 `llm/retry` 共用 itemId**
    // （`r:$retryId:$retry`，见 `core/items.dart`）—— 所以它到达时是
    // "更新已有条目"，不是新增一条。
    final call = previous is ModelRetryItem ? previous : null;
    final attempt = fields.retry(data);
    return ChatProjection.item(
      ModelRetryItem(
        itemId: itemId,
        seq: seq,
        updatedAt: time,
        turn: turn,
        // 次数从 `llm/retry` 继承（`llm/retry-started` 只有 retryId + retry）；
        // **冷启动时 `previous` 不在**，那就从**合并载荷**读回来
        // （`StoreItemPersister._mergedPayload`）—— 否则重启后只剩「重试 1/0」，
        // 连失败原因都没有（2026-11-04 真机）。
        retry: attempt.retry ?? call?.retry ?? 0,
        maxRetries: call?.maxRetries ?? attempt.maxRetries ?? 0,
        message: call?.message ?? attempt.failureMessage ?? '',
        code: call?.code ?? attempt.failureCode,
        started: true,
        delayMs: call?.delayMs ?? attempt.delayMs ?? 0,
      ),
    );
  }

  if (type == 'turn/end') {
    // 一轮结束。**这里产出两条**（DSH 同处也是两个独立节点）：
    //
    // 1. **过程摘要**（`turn-process`）—— 每轮都有：用时 + 消息/工具/子智能体
    //    计数（`TurnProcessNodeView.tsx`）。这是"这一轮到底干了什么"的收口，
    //    2026-10-19 之前手机上完全没有。
    // 2. **异常结局**（`turn-error` / `turn-max-tokens`）—— 只有异常才有，
    //    规则见下面每个分支（DSH `turn-error.ts:36-51` 的 `endFailure`）。
    //
    // 两条的 itemId 不同（`p:$turn` / `e:$turn`），所以不会互相覆盖。
    // 历史翻页可能只落到 `turn/end`（`turn/start` 在窗口外），那时
    // `turn` 号仍在这条事件自身上，轮次号不依赖跨事件状态。
    final end = fields.turnEnd(data);
    final turn = end.turn ?? 0;
    final kind = end.kind;
    final failed = kind == 'error';
    final stopped = kind == 'aborted' || kind == 'interrupted';
    final process = TurnProcessItem(
      itemId: 'p:$turn',
      seq: seq,
      updatedAt: time,
      turn: turn,
      // **用时不在手机上算**：它由电脑侧折进 `trajectory` 投影，渲染时按轮次号读
      // （`TurnProcessItem.statsWith` 的入参）。这里只落计数。
      messageCount: turnStats?.messages ?? 0,
      toolCallCount: turnStats?.tools ?? 0,
      subagentCount: turnStats?.subagents ?? 0,
      usage: turnStats?.usage,
      copyText: turnStats?.text ?? '',
      failed: failed,
      stopped: stopped,
    );

    if (failed) {
      // 模型侧报错：**用 DSH 的原文**（`reason.error.message`），
      // 不编一句"出错了"。真日志例：`Connection error.` / `TRANSPORT`。
      return ChatProjection.items([
        process,
        TurnOutcomeItem(
          itemId: itemId,
          seq: seq,
          updatedAt: time,
          kind: TurnOutcomeKind.error,
          message: end.errorMessage ?? '',
          code: end.errorCode,
          turn: turn,
        ),
      ]);
    }
    if (kind == 'interrupted') {
      // DSH 进程在这一轮结束前退出（真日志 6 条）。
      return ChatProjection.items([
        process,
        TurnOutcomeItem(
          itemId: itemId,
          seq: seq,
          updatedAt: time,
          kind: TurnOutcomeKind.interrupted,
          message: '电脑侧的 DSH 在这一轮结束前退出了。',
          turn: turn,
        ),
      ]);
    }
    if (kind == 'max-tokens') {
      // 输出到达 provider 的 token 上限（真日志 3 条）——DSH 单独一条提示，
      // 不算失败行（`turn-error.ts:49` 的原注释把 max-tokens 排除在失败外）。
      return ChatProjection.items([
        process,
        TurnOutcomeItem(
          itemId: itemId,
          seq: seq,
          updatedAt: time,
          kind: TurnOutcomeKind.maxTokens,
          message: '输出到达上限，这一轮被截断。',
          turn: turn,
        ),
      ]);
    }
    if (kind == 'aborted') {
      // 中止。**只有登出才显示失败行**（DSH `turn-error.ts:42-44`）：
      // 用户主动取消在 Web 上只显示"已停止的轮次摘要"，没有失败行。
      // 判据是 `reason.reason.kind === 'hook'` 且 hook 名是
      // `deepseek-account/signed-out`（第二层由端口读出来，判据仍在这里）。
      if (end.innerKind == 'hook' &&
          end.innerReason == 'deepseek-account/signed-out') {
        return ChatProjection.items([
          process,
          TurnOutcomeItem(
            itemId: itemId,
            seq: seq,
            updatedAt: time,
            kind: TurnOutcomeKind.signedOut,
            message: '因为你登出了 DeepSeek 账号，这一轮停止了。',
            code: 'ACCOUNT_SIGNED_OUT',
            turn: turn,
          ),
        ]);
      }
    }
    // completed / blocked / forked / plugin-merged / 用户主动 aborted：
    // **只有过程摘要，没有失败行**。`turn/end` 因此不再是 skip ——
    // 每个轮次都有一条收口（DSH 的 turn-process 也正是每轮都有）。
    return ChatProjection.items([process]);
  }

  if (type == 'compaction/start' ||
      type == 'compaction/summary' ||
      type == 'compaction/end') {
    // 一次自动压缩。三条事件共用同一个 itemId（`x:$compactionId`，
    // 见 `core/items.dart`），所以它们是"同一条目被更新三次"。
    //
    // **只有 `compaction/summary` 带内容**（摘要与被压掉的计数）；
    // `start` / `end` 只是生命周期边界（DSH 的 `compactSummary` 也只认
    // summary 与 checkpoint，`command.ts:101-121`）。
    //
    // **手动 `/compact` 不走这里**：DSH 的 `match` 对带 `sourceCommandId`
    // 的返回 null（`compaction.ts:42`），那种由命令卡呈现。所以这里
    // 见到 `sourceCommandId` 就跳过（不是失败）。
    final compaction = fields.compaction(data);
    if (compaction.isManual) {
      return const ChatProjection.skip('手动 /compact 由命令卡呈现');
    }
    final call = previous is CompactionItem ? previous : null;
    if (type != 'compaction/summary' && call == null) {
      // start / end 而前面没有 summary：这一条没有可显示的内容。
      return const ChatProjection.skip('压缩生命周期边界，无内容');
    }
    return ChatProjection.item(
      CompactionItem(
        itemId: itemId,
        seq: seq,
        updatedAt: time,
        turn: turn,
        // 摘要从 summary 继承（start / end 不带）。
        summary: type == 'compaction/summary'
            ? _compactSummaryText(compaction.summary)
            : call?.summary ?? '',
        // 两个计数照 DSH 的 `compactSummary`：**只认形状可信的值**
        // （判据在端口那一侧，见 `CompactionPayload.shadowedSeqs`）。
        shadowedItemCount: type == 'compaction/summary'
            ? compaction.shadowedSeqs?.length
            : call?.shadowedItemCount,
        shadowedTokenCount: type == 'compaction/summary'
            ? compaction.shadowedTokenCount
            : call?.shadowedTokenCount,
      ),
    );
  }

  if (type == 'workspace/changes') {
    // 一轮的改动记录（只带轮号，`workspace-changes/src/types.ts:106`）。
    // 卡片的**数据不在这里**：它按这条事件的 seq 向电脑要 `file.changes`
    // （宿主 `workspaceChanges` 的记录），手机不自己从工具调用推。
    final changedTurn = fields.changesTurn(data);
    if (changedTurn == null) {
      return const ChatProjection.skip('workspace/changes 缺 turn');
    }
    return ChatProjection.item(
      ChangesItem(itemId: itemId, seq: seq, updatedAt: time, turn: changedTurn),
    );
  }

  return ChatProjection.item(
    OtherItem(
      itemId: itemId,
      seq: seq,
      updatedAt: time,
      // `turn/start` 也走这条（不可见的记账条目）—— 它带着轮号，轮组靠它
      // 知道"从这一条开始是新的一轮"。
      turn: turn,
      eventType: type,
    ),
  );
}

/// 压缩摘要的正文：`summary` 块表里 text 块的拼接（DSH `command.ts:107-111`）。
///
/// 只认文本块；其它类型（图片等）跳过而不是摊平。空串 = 没有可显示的摘要。
String _compactSummaryText(List<ContentBlock> blocks) {
  final buffer = StringBuffer();
  for (final block in blocks) {
    if (block.kind != ContentBlockKind.text) continue;
    final text = block.text;
    if (text != null) buffer.write(text);
  }
  return buffer.toString().trim();
}

/// 投影结果：**零到多条**条目，或"这条事件被流式累加器接管了，别渲染"。
///
/// 用一个小类型而不是 `ChatItem?`：`null` 会被读成"投影失败"，
/// 而这里的第二种情况是**正常**的（流式 `chunk` 不进持久条目表）。
///
/// ## 为什么会有一个事件产出多条
///
/// `turn/end` 在 DSH 上是**两个独立节点**（`turn-process` 与
/// `turn-error`，各有自己的 seq 锚点，见 `register-node-renderers.ts:70-75`）。
/// 手机侧同一个事件也就产出两条：过程摘要（每轮都有）+ 异常结局（只有异常）。
/// 合成一条会让"用时"与"错误原文"抢同一行。
class ChatProjection {
  /// 单条目。**不是 const 构造器** —— 它要包一个运行时构造的列表
  /// （`const [item]` 在 `item` 是非常量时编译不过）。
  ChatProjection.item(ChatItem item) : items = [item], skipReason = null;

  const ChatProjection.items(this.items) : skipReason = null;

  const ChatProjection.skip(String this.skipReason) : items = const [];

  /// 要落进条目表的条目（**可能多条**，按落表顺序）。
  final List<ChatItem> items;

  /// 为什么不进条目表（诊断用）。
  final String? skipReason;

  /// 第一条（单条目事件的便捷读法）。**多条时只给第一条** ——
  /// 调用方要全表请读 [items]。
  ChatItem? get item => items.isEmpty ? null : items.first;

  /// 是否是一条要落表的条目。
  bool get isItem => item != null;
}

/// 带消息本体的事件类型（契约 §5.2 的表）。
const Set<String> messageEventTypes = <String>{
  'user/message',
  'system/message',
  'developer/message',
  'assistant/message',
};

/// 这个事件类型是不是"带消息本体"的。
bool isMessageEvent(String type) => messageEventTypes.contains(type);

/// 事件类型 → 消息角色。
MessageRole roleOfEvent(String type) => switch (type) {
  'user/message' => MessageRole.user,
  'assistant/message' => MessageRole.assistant,
  _ => MessageRole.system,
};

/// content 里图片 / 文件块的个数（附件标签用）。
int attachmentCountOf(List<ContentBlock> blocks) => blocks
    .where(
      (b) =>
          b.kind == ContentBlockKind.image || b.kind == ContentBlockKind.file,
    )
    .length;

/// 助手的思考过程（全部 `reasoning` 块拼接）。
String reasoningOf(List<ContentBlock> blocks) {
  final buffer = StringBuffer();
  for (final block in blocks) {
    if (block.kind != ContentBlockKind.reasoning) continue;
    final text = block.text;
    if (text != null) buffer.write(text);
  }
  return buffer.toString();
}

/// 从解好的块表取纯文本。
///
/// **只取 `text` 块**：`reasoning` 块也带文本，不按种类滤就会把思考过程混进正文
/// （真机日志里两种块并存）。块的种类由 `wire/` 判，这里只做"拼接"这件语义事。
String textOfContent(List<ContentBlock> blocks) {
  final buffer = StringBuffer();
  for (final block in blocks) {
    if (block.kind != ContentBlockKind.text) continue;
    final text = block.text;
    if (text != null) buffer.write(text);
  }
  return buffer.toString();
}

/// 工具结果的输出文本（文本块拼接，截断成明细）。
///
/// **截断**：一次 `ls` 可以有几十万字符，而明细是展开才看的一行区域。
String toolOutputOf(MessagePayload message, {int maxLength = 4000}) {
  final text = textOfContent(message.blocks).trim();
  if (text.isEmpty) return '';
  final single = text.replaceAll(RegExp(r'\r\n?'), '\n');
  return single.length <= maxLength
      ? single
      : '${single.substring(0, maxLength)}…';
}

/// 从工具结果自带的 diff hunks 折算 +N/−M（**没有专用卡的工具**，如 `apply_patch`）。
///
/// DSH 的 `diff-card-model.ts:29-41` 认的 hunk 形状是 `{path, oldText, newText}`；
/// 这里只取**行数统计**（正文由各自的卡自己画）。
///
/// **按折出来的 diff 行数算**（`diffStatOfTexts`），不是把旧文本全算删除、新文本
/// 全算新增：`{a,b} → {a,c}` 是 `+1 −1`，而早先这一版会报 `+2 −2` —— 同一个事实
/// 在两处（`edit` 卡与 `apply_patch` 卡）算出两个数。2026-11-15 由用户反馈的
/// "app 上显示 0" 那批用例抓到。
///
/// **hunks 从哪来**（`data.meta.diffs` 还是 `message.metadata.diffs`）不在这里判 ——
/// `EventFields.diffHunks` 已经把两处合成一份。
({int added, int removed})? diffStatOf(List<DiffHunk>? hunks) {
  if (hunks == null || hunks.isEmpty) return null;
  var added = 0;
  var removed = 0;
  for (final hunk in hunks) {
    final stat = diffStatOfTexts(hunk.oldText, hunk.newText);
    added += stat.added;
    removed += stat.removed;
  }
  if (added == 0 && removed == 0) return null;
  return (added: added, removed: removed);
}

/// 一行摘要（**截断**：它是列表里的一行，不是详情）。
String summarize(Object? value, {int maxLength = 120}) {
  if (value == null) return '';
  final text = value is String ? value : _flatten(value);
  final single = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return single.length <= maxLength
      ? single
      : '${single.substring(0, maxLength)}…';
}

// ---------------------------------------------------------------------------
// 工具参数行（照 DSH `ui-tool/.../tool-call-model.ts` 的 deriveSummary）
// ---------------------------------------------------------------------------

/// 工具名 → 行变体（DSH `TOOL_VARIANTS`，`tool-call-model.ts:45-72`）。
///
/// 只有**影响摘要取哪个键**的才列：`bash`/`pwsh` 取 `description` 再 `command`；
/// `read` 系取 `path`/`file_path`/`url`；`search` 系取 `query`/`pattern`/`url`；
/// `write`/`edit` 取 `path`/`file_path`。**未知工具走 `others`（无优先键）** ——
/// 与 DSH 的 `classifyTool(toolName) ?? 'others'` 同一条规则。
const Map<String, List<String>> _toolSummaryKeys = <String, List<String>>{
  'bash': ['description', 'command'],
  'pwsh': ['description', 'command'],
  'read': ['path', 'file_path', 'url'],
  'read_image': ['path', 'file_path', 'url'],
  'web_fetch': ['path', 'file_path', 'url'],
  'web_search': ['query', 'pattern', 'url'],
  'grep': ['query', 'pattern', 'url'],
  'glob': ['query', 'pattern', 'url'],
  'write': ['path', 'file_path'],
  'edit': ['path', 'file_path'],
};

/// 工具参数的一行摘要。
///
/// 逐条对照 DSH 的 `deriveSummary`（`tool-call-model.ts:227-241`）：
///
/// 1. `arguments` 不是合法 JSON（流式中断 / 被拒的调用原样保留）→ 取**首行**；
/// 2. 按变体取优先键（见 [_toolSummaryKeys]）的第一个非空字符串；
/// 3. 都没有 → 取参数里**第一个非空字符串值**（DSH 同款兜底）；
/// 4. 参数里一个字符串都没有 → 取原始 `arguments` 的首行。
///
/// 第 3 条是"未知工具也能说点有意义的东西"的那一条：真日志里
/// `tool_search` 的参数是 `{"query": "..."}`，而它不在变体表里 ——
/// 没有第 3 条就会退到第 4 条，显示一整行 JSON。
String toolArgumentsSummary({
  required String name,
  required String arguments,
  int maxLength = 120,
}) {
  if (arguments.isEmpty) return '';
  Object? parsed;
  try {
    parsed = jsonDecode(arguments);
  } catch (_) {
    // DSH 的同一条：解析失败就退回原始文本首行（不猜、不编）。
    return _firstLine(arguments, maxLength);
  }
  if (parsed is! Map) return _firstLine(arguments, maxLength);
  final keys = _toolSummaryKeys[name];
  if (keys != null) {
    for (final key in keys) {
      final value = parsed[key];
      if (value is String && value.isNotEmpty) {
        return _firstLine(value, maxLength);
      }
    }
  }
  for (final value in parsed.values) {
    if (value is String && value.isNotEmpty) {
      return _firstLine(value, maxLength);
    }
  }
  return _firstLine(arguments, maxLength);
}

/// 取首行并截断（DSH 的 `firstLine` + 我们的摘要上限）。
String _firstLine(String text, int maxLength) {
  final nl = text.indexOf('\n');
  final line = nl == -1 ? text : text.substring(0, nl);
  final single = line.replaceAll(RegExp(r'\s+'), ' ').trim();
  return single.length <= maxLength
      ? single
      : '${single.substring(0, maxLength)}…';
}

String _flatten(Object? value) {
  if (value is Map) {
    for (final key in const ['text', 'command', 'path', 'message', 'summary']) {
      final field = value[key];
      if (field is String && field.isNotEmpty) return field;
    }
    return value.keys.join(', ');
  }
  return '$value';
}

// 本文件**不读线上字段名**：事件载荷一律从 `EventFields` 取解好的值
// （端口在 `core/event_fields.dart`，实现在 `wire/event_fields.dart`）。
// 门禁 `data-no-field-name` 钉住它：`data/` 里不得把线上字段名当字面量传给取值助手。

// ---------------------------------------------------------------------------
// 交互投影（契约 §6.3：待处理集合是会话事件的投影）
// ---------------------------------------------------------------------------

/// 把一条 DSH 会话事件投影成**交互信号**（开一个待处理项 / 收束一个）。
///
/// ## 为什么待处理项从事件来，而不是电脑侧另推一份
///
/// 契约 §6.3 的原话："待处理集合是**会话事件的投影**，随 `ev` 帧一起到手机"，
/// 而这不是比喻 —— 审批的 ask 在 DSH 侧就是一条 `approval/asked` 会话事件
/// （`packages/interaction/user-approval/src/index.ts:225`，`request()` 在
/// dispatch 之前 append）；提问的 ask 是 `ask_user_question` 的 `tool/call`。
/// 于是手机不需要第二种推送通道，也不会有"两份待处理集合对不上"的问题。
///
/// ## 三类事件、三种收束
///
/// | 事件 | 信号 |
/// |---|---|
/// | `approval/asked` | 开（id 是卡的身份 `i:<id>`，见下） |
/// | `approval/decided` | 收束（同 `i:<id>` 覆盖） |
/// | `tool/call`（`ask_user_question`） | 开 |
/// | `tool/result` / 迟到的 `user-question-reply` | 收束 |
///
/// ## 审批的卡 id 是 `approval/asked.id`，**不看 `callId`**
///
/// `callId` 在 DSH 是**可选**的（`user-approval/src/types.ts:68-69`，落盘时"有才写"，
/// `src/index.ts:228`）；审批的原生身份是服务铸的 `ApprovalRequestId`
/// （`types.ts:13-17`），它与 `approval/decided` 一对一配对。连接器也以它为在途 claim 的键
/// （`connector/src/interaction-client.ts`），所以卡照开、答复照回 —— 没有 `callId` 也答得了。
///
/// Note: 为什么计划审查按提问渲染（`intent` 不进会话事件）——
/// 见 `.agents/notes/implemented/2026-10-10-interaction-to-phone-chain.md`。
///
/// @returns `null` = 这条事件与交互无关（绝大多数事件都是）。
InteractionSignal? interactionSignalOf({
  required String type,
  required int seq,
  required Object? data,
  required EventFields fields,
}) {
  if (type == 'approval/asked') {
    // 身份是 `id`（`ApprovalRequestId`）；`callId` 只作为"针对哪次工具调用"的关联字段。
    final asked = fields.approvalAsked(data);
    if (asked == null) return null;
    final toolName = asked.toolName ?? '工具';
    return InteractionOpened(
      InteractionItem(
        itemId: 'i:${asked.approvalId}',
        sid: '',
        callId: asked.callId,
        kind: InteractionKind.approval,
        toolName: toolName,
        // 有 reason 就照它说；否则退回"工具 X 请求越权执行"（照 DSH 桌面的措辞）。
        title: asked.reason ?? '工具 $toolName 请求越权执行',
      ),
    );
  }

  if (type == 'approval/decided') {
    final decided = fields.approvalDecided(data);
    if (decided == null) return null;
    return InteractionSettled('i:${decided.approvalId}');
  }

  if (type == 'tool/call') {
    // 名字、callId 与**解开的参数**都来自解码层：`arguments` 是 JSON 字符串这件事
    // 只在 `wire/events.dart` 里被断言（2026-10-25 之前这里按对象读 ⇒ 计划卡静默消失）。
    final call = fields.toolCall(data);
    if (call == null) return null;
    // **计划审查**：卡从这次 `tool/call` 造（`exit_plan_mode` 的 `arguments.plan` 就是整份计划）。
    // 与提问卡同一个 `t:<callId>` 身份 —— 连接器的 claim 用的是请求里的
    // `intent.callId`，而它**就是**这次工具调用的 id（`plan-mode/src/index.ts:329`）。
    if (call.name == exitPlanModeTool) {
      final plan = fields.planText(call.arguments);
      if (plan == null) return null;
      return InteractionOpened(
        InteractionItem(
          itemId: 't:${call.callId}',
          sid: '',
          callId: call.callId,
          kind: InteractionKind.plan,
          title: firstHeadingOf(plan) ?? '计划审查',
          detail: plan,
          // 答复里的"同意"只是**一个标记**：宿主的标签与题 id 在请求里，
          // 由连接器按请求重写（`kPlanApproveMark` 的注释）。
          approveLabel: kPlanApproveMark,
        ),
      );
    }
    if (call.name != askUserQuestionTool) {
      return null;
    }
    final questions = fields.interactionQuestions(call.arguments);
    if (questions.isEmpty) return null;
    final first = questions.first;
    return InteractionOpened(
      InteractionItem(
        itemId: 't:${call.callId}',
        sid: '',
        callId: call.callId,
        kind: InteractionKind.question,
        title: first.question,
        header: first.header ?? '',
        detail: first.detail ?? '',
        options: first.options,
        multiSelect: first.multiSelect,
        questions: questions,
      ),
    );
  }

  if (type == 'tool/result') {
    // 结果与调用共用同一个 itemId（`core/items.dart` 的配对规则）。
    final result = fields.toolResult(data);
    if (result == null) return null;
    return InteractionSettled('t:${result.callId}');
  }

  if (type == 'user/message') {
    // 迟到的答复：DSH 把它 steer 成一条 `source.kind='user-question-reply'` 的
    // 用户消息，而那条消息同时是投影里"这个问题已关闭"的记录
    // （`user-questions/src/index.ts:186-191`）。
    final reply = fields.questionReply(data);
    if (reply == null) return null;
    return InteractionSettled('t:${reply.callId}');
  }

  return null;
}
