import 'package:flutter/material.dart';

/// DSH Mobile 色板（**黑曜石深色**，Crisp Ocean Craft v3）。
///
/// Note: 为什么移动端色板有意偏离 DSH 桌面 `design-platform.css` —— 见
/// `.agents/notes/implemented/2026-12-16-ui-redesign-v3-ocean-craft.md` 与
/// `docs/design-and-tech-plan.md` §5.1。
///
/// ## 为什么这些还是 `static const`
///
/// 全 App 有 250+ 处 `DshColors.x`，其中不少在 `const` 上下文里
/// （`const ColoredBox(color: DshColors.ctxSystem)`、
/// `const Divider(..., color: DshColors.layer2)`、
/// `const TextStyle(..., color: DshColors.labelCaption)`）。
/// 所以这一套保持 const（黑曜石深色）；浅色套（冰川白）是 [DshLightColors]；
/// 运行时按亮暗读取 [DshColorTokens]（`context.dshColors`）。
abstract final class DshColors {
  // ---- 背景层（黑曜石深色阶梯） ----
  static const bgBase = Color(0xFF0C0E13); // 根画布 / 对话画布
  static const sidebar = Color(0xFF0C0E13); // 平板常驻侧栏底
  static const layer1 = Color(0xFF141720); // 浮层卡片 / 面板表面
  static const layer2 = Color(0xFF1C202B); // 抬升表面（配顶部 0.5px 极细高光）
  static const layer3 = Color(0xFF232836); // 中性胶囊 / 次级按钮底
  static const menu = Color(0xFF1C202B); // 浮层 / 菜单
  /// 用户消息气泡（深海藏蓝底，告别灰框）。
  static const bubble = Color(0xFF1C2542);

  /// 悬浮输入卡底色（抬升黑曜石卡片）。
  static const composer = Color(0xFF141720);

  /// 发丝级分隔线与轻描边（深色叠白 6.5% / 8.5% / 14% / 20%）。
  static const borderL1 = Color(0x11FFFFFF); // rgba(255,255,255,0.065)
  static const borderL2 = Color(0x16FFFFFF); // rgba(255,255,255,0.085)
  static const borderL3 = Color(0x24FFFFFF); // rgba(255,255,255,0.14)
  static const borderL4 = Color(0x33FFFFFF); // rgba(255,255,255,0.20)

  /// 代码块底色与头部 banner。
  static const codeBlock = Color(0xFF12151E);
  static const codeBlockBanner = Color(0xFF191D28);

  /// 行内代码冰蓝灰胶囊（Crisp Ocean Craft 专属）。
  static const inlineCodeBg = Color(0x245C7CFA); // rgba(92,124,250,0.14)
  static const inlineCodeInk = Color(0xFF9DB5FF);

  // ---- 文字（在所有深色表面均满足 ≥4.5:1） ----
  static const labelPrimary = Color(0xFFF2F4F8);
  static const labelSecondary = Color(0xFFB6BFCE);
  static const labelTertiary = Color(0xFF9DA8BA);
  static const labelCaption = Color(0xFF9AA5B8);
  static const labelPrimaryDimmed = Color(0xFFE2E7F0);
  static const onAccent = Color(0xFFFFFFFF); // 深海蓝主按钮上的纯白文字/图标

  // ---- 强调 / 交互（DeepSeek 深海蓝） ----
  static const accentBlue = Color(0xFF5C7CFA);
  static const brandSoft = Color(0x2B5C7CFA); // rgba(92,124,250,0.17)
  static const brandInk = Color(0xFF8FA8FF);
  static const businessBlue = Color(0xFF8FA8FF);
  static const hover = Color(0x14FFFFFF); // 白 ~8%
  static const active = Color(0x24FFFFFF); // 白 ~14%

  // ---- 新会话 Hero 徽标 ----
  static const stateBusinessTertiary = Color(0xFF1B233D);
  static const labelPrimaryBluish = Color(0xFF9DB5FF);

  // ---- 角色 / 徽标(时间线)----
  static const roleContext = Color(0xFF22C55E);
  static const roleContextBg = Color(0xFF172C21);
  static const roleAssistant = Color(0xFF9B7BFF);
  static const roleTool = Color(0xFFF59E0B);
  static const roleToolBg = Color(0xFF292114);
  static const error = Color(0xFFEF4444);

  // ---- 状态点 ----
  static const stateSuccess = Color(0xFF22C55E);
  static const stateError = Color(0xFFEF4444);
  static const stateIdle = Color(0xFF4B5563);
  static const stateWarn = Color(0xFFF59E0B);

  /// 已完成 / 已合并态（对应 DSH `--dsw-alias-state-done-primary`，见 `docs/adr/0416-session-row-forge-badges.md`）。
  static const stateDone = Color(0xFF9B7BFF);

  // ---- 柔色状态底 ----
  static const stateSuccessSoft = Color(0x2622C55E); // 15%
  static const stateWarnSoft = Color(0x26F59E0B); // 15%
  static const stateErrorSoft = Color(0x29EF4444); // 16%

  // ---- 上下文用量分段 ----
  static const ctxSystem = Color(0xFF8792A6);
  static const ctxTools = Color(0xFFA78BFA);
  static const ctxMessages = Color(0xFF5C7CFA);

  // ---- diff(代码变更,深色)----
  static const codeDiffAdd = Color(0x1F22C55E); // 绿 @12%
  static const codeDiffDel = Color(0x1FEF4444); // 红 @12%
  static const fileDiffAddBg = Color(0xFF16291E);
  static const fileDiffAddMarker = Color(0xFF4ADE80);
  static const fileDiffDelBg = Color(0xFF31191B);
  static const fileDiffDelMarker = Color(0xFFF87171);
  static const fileDiffAddGutter = Color(0xFF102017);
  static const fileDiffDelGutter = Color(0xFF261214);

  /// 分隔线:深色叠白。
  static Color border([double alpha = 0.085]) =>
      Color.fromRGBO(255, 255, 255, alpha);
}

/// 主题模式（照 DSH `ui-theme/src/theme-settings.ts` 的三档）。
///
/// 放在 theme 层而不是 model 层：它描述的是"用哪一套色板"，
/// 而色板就在这一层。model 层的 [ThemeController] 持它的真值。
enum DshThemeMode {
  /// 跟随系统（DSH 默认）：手机夜间模式自动生效。
  system,

  /// 浅色（`design-platform.css` 的 `:root`）。
  light,

  /// 深色（`design-platform.css` 的 `body[data-ds-dark-theme]`）。
  dark;

  /// 落盘用的字面量（偏好表存这个，不存枚举下标 —— 下标会随枚举重排而变）。
  String get wire => name;

  /// 从盘上读回来的值解析；认不出来的退回 [system]（不猜）。
  static DshThemeMode fromWire(String? value) {
    for (final mode in DshThemeMode.values) {
      if (mode.name == value) return mode;
    }
    return DshThemeMode.system;
  }
}

/// DSH Mobile **冰川白浅色**色板（Crisp Ocean Craft v3 主推浅色）。
///
/// 表面层级由冰川底画布 `#F6F7FB` → 纯白浮层卡 `#FFFFFF` → 轻冷灰抬升 `#F0F2F7`
/// 构成，搭配柔和弥散阴影与发丝级冷灰边线，告别老旧 1px 重灰框。
abstract final class DshLightColors {
  // ---- 背景层（冰川白阶梯） ----
  static const bgBase = Color(0xFFFFFFFF); // 对话纯白画布
  static const sidebar = Color(0xFFF6F7FB); // 冰川画布（首页底与平板左侧栏）
  static const layer1 = Color(0xFFFFFFFF); // 浮层白卡
  static const layer2 = Color(0xFFF0F2F7); // 抬升 / 次级控件底
  static const layer3 = Color(0xFFE8ECF4); // 选中态 / 紧凑徽标底
  static const menu = Color(0xFFFFFFFF); // 菜单 / 浮层
  static const bubble = Color(0xFFEEF2FF); // 用户消息淡海蓝气泡
  static const composer = Color(0xFFFFFFFF); // 24dp 柔光悬浮白卡

  /// 发丝级分隔线与轻描边（冷墨蓝 `rgba(15, 23, 42, …)`）。
  static const borderL1 = Color(0x0F0F172A); // 6%
  static const borderL2 = Color(0x130F172A); // 7.5%
  static const borderL3 = Color(0x210F172A); // 13%
  static const borderL4 = Color(0x2E0F172A); // 18%

  /// 代码块与冰蓝灰行内代码胶囊。
  static const codeBlock = Color(0xFFF6F7FB);
  static const codeBlockBanner = Color(0xFFF0F2F7);
  static const inlineCodeBg = Color(0xFFEEF2FA);
  static const inlineCodeInk = Color(0xFF26439E);

  // ---- 文字（在全部浅色表面均 ≥4.5:1） ----
  static const labelPrimary = Color(0xFF10141F);
  static const labelSecondary = Color(0xFF434B5C);
  static const labelTertiary = Color(0xFF596377);
  static const labelCaption = Color(0xFF5E687D);
  static const labelPrimaryDimmed = Color(0xFF1E2436);
  static const onAccent = Color(0xFFFFFFFF);

  // ---- 强调 / 交互（DeepSeek 深海蓝） ----
  static const accentBlue = Color(0xFF3B5BFF);
  static const brandSoft = Color(0x1A3B5BFF); // rgba(59,91,255,0.10)
  static const brandInk = Color(0xFF2744D6);
  static const businessBlue = Color(0xFF2744D6);
  static const hover = Color(0x0F0F172A); // 6%
  static const active = Color(0x1A0F172A); // 10%

  // ---- 新会话 Hero 徽标 ----
  static const stateBusinessTertiary = Color(0xFFEEF2FF);
  static const labelPrimaryBluish = Color(0xFF2744D6);

  // ---- 角色 / 徽标 ----
  static const roleContext = Color(0xFF16A34A);
  static const roleContextBg = Color(0xFFE8F7EE);
  static const roleAssistant = Color(0xFF6D5BD0);
  static const roleTool = Color(0xFFD97706);
  static const roleToolBg = Color(0xFFFEF3E2);
  static const error = Color(0xFFDC2626);

  // ---- 状态点 ----
  static const stateSuccess = Color(0xFF16A34A);
  static const stateError = Color(0xFFDC2626);
  static const stateIdle = Color(0xFFCBD5E1);
  static const stateWarn = Color(0xFFD97706);

  /// 已完成 / 已合并态（对应 DSH `--dsw-alias-state-done-primary`，见 `docs/adr/0416-session-row-forge-badges.md`）。
  static const stateDone = Color(0xFF6D5BD0);

  // ---- 柔色状态底 ----
  static const stateSuccessSoft = Color(0x1C16A34A); // 11%
  static const stateWarnSoft = Color(0x1CD97706); // 11%
  static const stateErrorSoft = Color(0x1ADC2626); // 10%

  // ---- 上下文用量分段 ----
  static const ctxSystem = Color(0xFF646E82);
  static const ctxTools = Color(0xFF7C5CD6);
  static const ctxMessages = Color(0xFF3B5BFF);

  // ---- diff（浅色）----
  static const codeDiffAdd = Color(0x1416A34A); // green @8%
  static const codeDiffDel = Color(0x14DC2626); // red @8%
  static const fileDiffAddBg = Color(0xFFE9F7EE);
  static const fileDiffAddMarker = Color(0xFF15803D);
  static const fileDiffDelBg = Color(0xFFFDECEC);
  static const fileDiffDelMarker = Color(0xFFC52B2B);
  static const fileDiffAddGutter = Color(0xFFF1FBF4);
  static const fileDiffDelGutter = Color(0xFFFEF3F3);

  /// 分隔线：浅色冷墨蓝微透明边。
  static Color border([double alpha = 0.075]) =>
      Color.fromRGBO(15, 23, 42, alpha);
}

/// 运行时的色板（ThemeExtension）。
///
/// ## 为什么需要它
///
/// `DshColors`（深色）与 `DshLightColors`（浅色）都是 const 类，
/// 而 UI 要知道"当下用哪一套"。Flutter 给这条路的缝是
/// [ThemeExtension]（`packages/flutter/lib/src/material/theme.dart`）：
/// 它随 `ThemeData` 一起下发，`Theme.of(context)` 一读就到，
/// 亮暗变化时**自动跟着重建**（不需要自己发通知）。
///
/// 读法：`Theme.of(context).dshColors`（见下面的扩展 getter）。
///
/// ## 与两个 const 类的关系
///
/// 它是**同一组 token 的第三份列举**，但只做"选一套"这一件事：
/// 每个字段的值取自 `DshColors` 或 `DshLightColors`，自己不定义色值。
/// 所以核对 DSH 源码时仍然只有两处（两个 const 类）。
class DshColorTokens extends ThemeExtension<DshColorTokens> {
  const DshColorTokens._({
    required this.brightness,
    required this.bgBase,
    required this.sidebar,
    required this.layer1,
    required this.layer2,
    required this.layer3,
    required this.menu,
    required this.bubble,
    required this.composer,
    required this.glassSurface,
    required this.borderL2,
    required this.borderL3,
    required this.borderL4,
    required this.borderL1,
    required this.codeBlock,
    required this.codeBlockBanner,
    required this.inlineCodeBg,
    required this.inlineCodeInk,
    required this.labelPrimary,
    required this.labelSecondary,
    required this.labelTertiary,
    required this.labelCaption,
    required this.labelPrimaryDimmed,
    required this.onAccent,
    required this.accentBlue,
    required this.brandSoft,
    required this.brandInk,
    required this.businessBlue,
    required this.hover,
    required this.active,
    required this.stateBusinessTertiary,
    required this.labelPrimaryBluish,
    required this.roleContext,
    required this.roleContextBg,
    required this.roleAssistant,
    required this.roleTool,
    required this.roleToolBg,
    required this.error,
    required this.stateSuccess,
    required this.stateError,
    required this.stateIdle,
    required this.stateWarn,
    required this.stateDone,
    required this.stateSuccessSoft,
    required this.stateWarnSoft,
    required this.stateErrorSoft,
    required this.ctxSystem,
    required this.ctxTools,
    required this.ctxMessages,
    required this.codeDiffAdd,
    required this.codeDiffDel,
    required this.fileDiffAddBg,
    required this.fileDiffAddMarker,
    required this.fileDiffDelBg,
    required this.fileDiffDelMarker,
    required this.fileDiffAddGutter,
    required this.fileDiffDelGutter,
  });

  /// 深色那一套。
  const DshColorTokens.dark()
    : this._(
        brightness: Brightness.dark,
        bgBase: DshColors.bgBase,
        sidebar: DshColors.sidebar,
        layer1: DshColors.layer1,
        layer2: DshColors.layer2,
        layer3: DshColors.layer3,
        menu: DshColors.menu,
        bubble: DshColors.bubble,
        composer: DshColors.composer,
        glassSurface: DshColors.layer1,
        borderL2: DshColors.borderL2,
        borderL3: DshColors.borderL3,
        borderL4: DshColors.borderL4,
        borderL1: DshColors.borderL1,
        codeBlock: DshColors.codeBlock,
        codeBlockBanner: DshColors.codeBlockBanner,
        inlineCodeBg: DshColors.inlineCodeBg,
        inlineCodeInk: DshColors.inlineCodeInk,
        labelPrimary: DshColors.labelPrimary,
        labelSecondary: DshColors.labelSecondary,
        labelTertiary: DshColors.labelTertiary,
        labelCaption: DshColors.labelCaption,
        labelPrimaryDimmed: DshColors.labelPrimaryDimmed,
        onAccent: DshColors.onAccent,
        accentBlue: DshColors.accentBlue,
        brandSoft: DshColors.brandSoft,
        brandInk: DshColors.brandInk,
        businessBlue: DshColors.businessBlue,
        hover: DshColors.hover,
        active: DshColors.active,
        stateBusinessTertiary: DshColors.stateBusinessTertiary,
        labelPrimaryBluish: DshColors.labelPrimaryBluish,
        roleContext: DshColors.roleContext,
        roleContextBg: DshColors.roleContextBg,
        roleAssistant: DshColors.roleAssistant,
        roleTool: DshColors.roleTool,
        roleToolBg: DshColors.roleToolBg,
        error: DshColors.error,
        stateSuccess: DshColors.stateSuccess,
        stateError: DshColors.stateError,
        stateIdle: DshColors.stateIdle,
        stateWarn: DshColors.stateWarn,
        stateDone: DshColors.stateDone,
        stateSuccessSoft: DshColors.stateSuccessSoft,
        stateWarnSoft: DshColors.stateWarnSoft,
        stateErrorSoft: DshColors.stateErrorSoft,
        ctxSystem: DshColors.ctxSystem,
        ctxTools: DshColors.ctxTools,
        ctxMessages: DshColors.ctxMessages,
        codeDiffAdd: DshColors.codeDiffAdd,
        codeDiffDel: DshColors.codeDiffDel,
        fileDiffAddBg: DshColors.fileDiffAddBg,
        fileDiffAddMarker: DshColors.fileDiffAddMarker,
        fileDiffDelBg: DshColors.fileDiffDelBg,
        fileDiffDelMarker: DshColors.fileDiffDelMarker,
        fileDiffAddGutter: DshColors.fileDiffAddGutter,
        fileDiffDelGutter: DshColors.fileDiffDelGutter,
      );

  /// 浅色那一套。
  const DshColorTokens.light()
    : this._(
        brightness: Brightness.light,
        bgBase: DshLightColors.bgBase,
        sidebar: DshLightColors.sidebar,
        layer1: DshLightColors.layer1,
        layer2: DshLightColors.layer2,
        layer3: DshLightColors.layer3,
        menu: DshLightColors.menu,
        bubble: DshLightColors.bubble,
        composer: DshLightColors.composer,
        glassSurface: DshLightColors.layer1,
        borderL2: DshLightColors.borderL2,
        borderL3: DshLightColors.borderL3,
        borderL4: DshLightColors.borderL4,
        borderL1: DshLightColors.borderL1,
        codeBlock: DshLightColors.codeBlock,
        codeBlockBanner: DshLightColors.codeBlockBanner,
        inlineCodeBg: DshLightColors.inlineCodeBg,
        inlineCodeInk: DshLightColors.inlineCodeInk,
        labelPrimary: DshLightColors.labelPrimary,
        labelSecondary: DshLightColors.labelSecondary,
        labelTertiary: DshLightColors.labelTertiary,
        labelCaption: DshLightColors.labelCaption,
        labelPrimaryDimmed: DshLightColors.labelPrimaryDimmed,
        onAccent: DshLightColors.onAccent,
        accentBlue: DshLightColors.accentBlue,
        brandSoft: DshLightColors.brandSoft,
        brandInk: DshLightColors.brandInk,
        businessBlue: DshLightColors.businessBlue,
        hover: DshLightColors.hover,
        active: DshLightColors.active,
        stateBusinessTertiary: DshLightColors.stateBusinessTertiary,
        labelPrimaryBluish: DshLightColors.labelPrimaryBluish,
        roleContext: DshLightColors.roleContext,
        roleContextBg: DshLightColors.roleContextBg,
        roleAssistant: DshLightColors.roleAssistant,
        roleTool: DshLightColors.roleTool,
        roleToolBg: DshLightColors.roleToolBg,
        error: DshLightColors.error,
        stateSuccess: DshLightColors.stateSuccess,
        stateError: DshLightColors.stateError,
        stateIdle: DshLightColors.stateIdle,
        stateWarn: DshLightColors.stateWarn,
        stateDone: DshLightColors.stateDone,
        stateSuccessSoft: DshLightColors.stateSuccessSoft,
        stateWarnSoft: DshLightColors.stateWarnSoft,
        stateErrorSoft: DshLightColors.stateErrorSoft,
        ctxSystem: DshLightColors.ctxSystem,
        ctxTools: DshLightColors.ctxTools,
        ctxMessages: DshLightColors.ctxMessages,
        codeDiffAdd: DshLightColors.codeDiffAdd,
        codeDiffDel: DshLightColors.codeDiffDel,
        fileDiffAddBg: DshLightColors.fileDiffAddBg,
        fileDiffAddMarker: DshLightColors.fileDiffAddMarker,
        fileDiffDelBg: DshLightColors.fileDiffDelBg,
        fileDiffDelMarker: DshLightColors.fileDiffDelMarker,
        fileDiffAddGutter: DshLightColors.fileDiffAddGutter,
        fileDiffDelGutter: DshLightColors.fileDiffDelGutter,
      );

  final Brightness brightness;
  final Color bgBase;
  final Color sidebar;
  final Color layer1;
  final Color layer2;
  final Color layer3;
  final Color menu;
  final Color bubble;
  final Color composer;

  /// 专用于固定悬浮壳；不复用滚动内容的 `layer1` 透明度。
  final Color glassSurface;
  final Color borderL2;
  final Color borderL3;
  final Color borderL4;
  final Color borderL1;
  final Color codeBlock;
  final Color codeBlockBanner;
  final Color inlineCodeBg;
  final Color inlineCodeInk;
  final Color labelPrimary;
  final Color labelSecondary;
  final Color labelTertiary;
  final Color labelCaption;
  final Color labelPrimaryDimmed;
  final Color onAccent;
  final Color accentBlue;
  final Color brandSoft;
  final Color brandInk;
  final Color businessBlue;
  final Color hover;
  final Color active;
  final Color stateBusinessTertiary;
  final Color labelPrimaryBluish;
  final Color roleContext;
  final Color roleContextBg;
  final Color roleAssistant;
  final Color roleTool;
  final Color roleToolBg;
  final Color error;
  final Color stateSuccess;
  final Color stateError;
  final Color stateIdle;
  final Color stateWarn;
  final Color stateDone;
  final Color stateSuccessSoft;
  final Color stateWarnSoft;
  final Color stateErrorSoft;
  final Color ctxSystem;
  final Color ctxTools;
  final Color ctxMessages;
  final Color codeDiffAdd;
  final Color codeDiffDel;
  final Color fileDiffAddBg;
  final Color fileDiffAddMarker;
  final Color fileDiffDelBg;
  final Color fileDiffDelMarker;
  final Color fileDiffAddGutter;
  final Color fileDiffDelGutter;

  /// 分隔线（深色叠白 / 浅色冷墨蓝）。
  Color border([double alpha = 0.085]) => brightness == Brightness.dark
      ? Color.fromRGBO(255, 255, 255, alpha)
      : Color.fromRGBO(15, 23, 42, alpha);

  /// 卡片柔和弥散阴影（替代重灰 1px 描边）。
  List<BoxShadow> get cardShadows => brightness == Brightness.dark
      ? const [
          BoxShadow(
            color: Color(0x47000000),
            blurRadius: 14,
            offset: Offset(0, 3),
          ),
        ]
      : const [
          BoxShadow(
            color: Color(0x0A10141F),
            blurRadius: 10,
            offset: Offset(0, 2),
          ),
          BoxShadow(
            color: Color(0x0810141F),
            blurRadius: 2,
            offset: Offset(0, 0.5),
          ),
        ];

  /// 悬浮输入卡柔光弥散阴影。
  List<BoxShadow> get composerShadows => brightness == Brightness.dark
      ? const [
          BoxShadow(
            color: Color(0x70000000),
            blurRadius: 28,
            offset: Offset(0, 8),
          ),
        ]
      : const [
          BoxShadow(
            color: Color(0x1110141F),
            blurRadius: 24,
            offset: Offset(0, 4),
          ),
          BoxShadow(
            color: Color(0x0910141F),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ];

  /// 为页面画布与固定悬浮壳派生 alpha；正文、代码、气泡、侧栏与列表表面保持实色。
  ///
  /// 根背景透出壁纸；输入卡和 [glassSurface] 是唯一可透明的前景表面。
  /// 派生一份只在这里动，色值真值源仍然只有深浅两套 const 类。
  ///
  /// Note: 为什么是派生而不是给每个字段加 alpha —— 见
  /// `.agents/notes/archived/2026-10-31-wallpaper-and-surface-alpha.md`；
  /// 哪些表面随透明度变（只画布与固定外壳）见
  /// `.agents/notes/implemented/2026-12-13-mobile-ui-foundation-phase1.md`。
  ///
  /// ## 只降"表面"，不降文字
  ///
  /// `labelPrimary` / `accentBlue` / `border*` 一律保持原样：
  /// 把它们也降 alpha，壁纸上就再也读不出字。用户把表面调到多透明是
  /// 他自己的事（`model/appearance.dart` 不设下限），但文字**不该跟着消失**
  /// —— 那是"没法调回来"，不是"更透明"。
  DshColorTokens withSurfaceAlpha(double surfaceAlpha) {
    if (surfaceAlpha >= 1) return this;
    return DshColorTokens._(
      brightness: brightness,
      bgBase: _surface(bgBase, surfaceAlpha),
      sidebar: sidebar,
      layer1: layer1,
      layer2: layer2,
      layer3: layer3,
      menu: menu,
      bubble: bubble,
      composer: _surface(composer, surfaceAlpha),
      glassSurface: _surface(glassSurface, surfaceAlpha),
      borderL2: borderL2,
      borderL3: borderL3,
      borderL4: borderL4,
      borderL1: borderL1,
      codeBlock: codeBlock,
      codeBlockBanner: codeBlockBanner,
      inlineCodeBg: inlineCodeBg,
      inlineCodeInk: inlineCodeInk,
      labelPrimary: labelPrimary,
      labelSecondary: labelSecondary,
      labelTertiary: labelTertiary,
      labelCaption: labelCaption,
      labelPrimaryDimmed: labelPrimaryDimmed,
      onAccent: onAccent,
      accentBlue: accentBlue,
      brandSoft: brandSoft,
      brandInk: brandInk,
      businessBlue: businessBlue,
      hover: hover,
      active: active,
      stateBusinessTertiary: stateBusinessTertiary,
      labelPrimaryBluish: labelPrimaryBluish,
      roleContext: roleContext,
      roleContextBg: roleContextBg,
      roleAssistant: roleAssistant,
      roleTool: roleTool,
      roleToolBg: roleToolBg,
      error: error,
      stateSuccess: stateSuccess,
      stateError: stateError,
      stateIdle: stateIdle,
      stateWarn: stateWarn,
      stateDone: stateDone,
      stateSuccessSoft: stateSuccessSoft,
      stateWarnSoft: stateWarnSoft,
      stateErrorSoft: stateErrorSoft,
      ctxSystem: ctxSystem,
      ctxTools: ctxTools,
      ctxMessages: ctxMessages,
      codeDiffAdd: codeDiffAdd,
      codeDiffDel: codeDiffDel,
      fileDiffAddBg: fileDiffAddBg,
      fileDiffAddMarker: fileDiffAddMarker,
      fileDiffDelBg: fileDiffDelBg,
      fileDiffDelMarker: fileDiffDelMarker,
      fileDiffAddGutter: fileDiffAddGutter,
      fileDiffDelGutter: fileDiffDelGutter,
    );
  }

  /// 按比例降一个表面色的 alpha（原色可能本身就带 alpha，比如 mask）。
  static Color _surface(Color base, double surfaceAlpha) =>
      base.withValues(alpha: base.a * surfaceAlpha);

  /// 逐字段复制。
  ///
  /// 返回类型收到 [ThemeExtension] 的签名约束（`ThemeExtension<T> copyWith()`），
  /// 调用方按需向下转型。字段全可选项：无参调用时所有字段都取原值。
  @override
  ThemeExtension<DshColorTokens> copyWith({
    Brightness? brightness,
    Color? bgBase,
    Color? sidebar,
    Color? layer1,
    Color? layer2,
    Color? layer3,
    Color? menu,
    Color? bubble,
    Color? composer,
    Color? glassSurface,
    Color? borderL2,
    Color? borderL3,
    Color? borderL4,
    Color? borderL1,
    Color? codeBlock,
    Color? codeBlockBanner,
    Color? inlineCodeBg,
    Color? inlineCodeInk,
    Color? labelPrimary,
    Color? labelSecondary,
    Color? labelTertiary,
    Color? labelCaption,
    Color? labelPrimaryDimmed,
    Color? onAccent,
    Color? accentBlue,
    Color? brandSoft,
    Color? brandInk,
    Color? businessBlue,
    Color? hover,
    Color? active,
    Color? stateBusinessTertiary,
    Color? labelPrimaryBluish,
    Color? roleContext,
    Color? roleContextBg,
    Color? roleAssistant,
    Color? roleTool,
    Color? roleToolBg,
    Color? error,
    Color? stateSuccess,
    Color? stateError,
    Color? stateIdle,
    Color? stateWarn,
    Color? stateDone,
    Color? stateSuccessSoft,
    Color? stateWarnSoft,
    Color? stateErrorSoft,
    Color? ctxSystem,
    Color? ctxTools,
    Color? ctxMessages,
    Color? codeDiffAdd,
    Color? codeDiffDel,
    Color? fileDiffAddBg,
    Color? fileDiffAddMarker,
    Color? fileDiffDelBg,
    Color? fileDiffDelMarker,
    Color? fileDiffAddGutter,
    Color? fileDiffDelGutter,
  }) => DshColorTokens._(
    brightness: brightness ?? this.brightness,
    bgBase: bgBase ?? this.bgBase,
    sidebar: sidebar ?? this.sidebar,
    layer1: layer1 ?? this.layer1,
    layer2: layer2 ?? this.layer2,
    layer3: layer3 ?? this.layer3,
    menu: menu ?? this.menu,
    bubble: bubble ?? this.bubble,
    composer: composer ?? this.composer,
    glassSurface: glassSurface ?? this.glassSurface,
    borderL2: borderL2 ?? this.borderL2,
    borderL3: borderL3 ?? this.borderL3,
    borderL4: borderL4 ?? this.borderL4,
    borderL1: borderL1 ?? this.borderL1,
    codeBlock: codeBlock ?? this.codeBlock,
    codeBlockBanner: codeBlockBanner ?? this.codeBlockBanner,
    inlineCodeBg: inlineCodeBg ?? this.inlineCodeBg,
    inlineCodeInk: inlineCodeInk ?? this.inlineCodeInk,
    labelPrimary: labelPrimary ?? this.labelPrimary,
    labelSecondary: labelSecondary ?? this.labelSecondary,
    labelTertiary: labelTertiary ?? this.labelTertiary,
    labelCaption: labelCaption ?? this.labelCaption,
    labelPrimaryDimmed: labelPrimaryDimmed ?? this.labelPrimaryDimmed,
    onAccent: onAccent ?? this.onAccent,
    accentBlue: accentBlue ?? this.accentBlue,
    brandSoft: brandSoft ?? this.brandSoft,
    brandInk: brandInk ?? this.brandInk,
    businessBlue: businessBlue ?? this.businessBlue,
    hover: hover ?? this.hover,
    active: active ?? this.active,
    stateBusinessTertiary: stateBusinessTertiary ?? this.stateBusinessTertiary,
    labelPrimaryBluish: labelPrimaryBluish ?? this.labelPrimaryBluish,
    roleContext: roleContext ?? this.roleContext,
    roleContextBg: roleContextBg ?? this.roleContextBg,
    roleAssistant: roleAssistant ?? this.roleAssistant,
    roleTool: roleTool ?? this.roleTool,
    roleToolBg: roleToolBg ?? this.roleToolBg,
    error: error ?? this.error,
    stateSuccess: stateSuccess ?? this.stateSuccess,
    stateError: stateError ?? this.stateError,
    stateIdle: stateIdle ?? this.stateIdle,
    stateWarn: stateWarn ?? this.stateWarn,
    stateDone: stateDone ?? this.stateDone,
    stateSuccessSoft: stateSuccessSoft ?? this.stateSuccessSoft,
    stateWarnSoft: stateWarnSoft ?? this.stateWarnSoft,
    stateErrorSoft: stateErrorSoft ?? this.stateErrorSoft,
    ctxSystem: ctxSystem ?? this.ctxSystem,
    ctxTools: ctxTools ?? this.ctxTools,
    ctxMessages: ctxMessages ?? this.ctxMessages,
    codeDiffAdd: codeDiffAdd ?? this.codeDiffAdd,
    codeDiffDel: codeDiffDel ?? this.codeDiffDel,
    fileDiffAddBg: fileDiffAddBg ?? this.fileDiffAddBg,
    fileDiffAddMarker: fileDiffAddMarker ?? this.fileDiffAddMarker,
    fileDiffDelBg: fileDiffDelBg ?? this.fileDiffDelBg,
    fileDiffDelMarker: fileDiffDelMarker ?? this.fileDiffDelMarker,
    fileDiffAddGutter: fileDiffAddGutter ?? this.fileDiffAddGutter,
    fileDiffDelGutter: fileDiffDelGutter ?? this.fileDiffDelGutter,
  );

  /// 主题切换时的插值。
  ///
  /// **不做逐色插值**：亮暗切换是一次"换套"，不是渐变 ——
  /// 逐个 `Color.lerp` 会在中途产生一堆两套都不是的颜色（发灰的层级），
  /// 而 DSH 的换主题也是瞬时切换（`boot-theme.ts` 直接改 data 属性）。
  /// 所以过半就整体换成另一套。
  @override
  ThemeExtension<DshColorTokens> lerp(
    covariant ThemeExtension<DshColorTokens>? other,
    double t,
  ) {
    if (other is! DshColorTokens) return this;
    return t < 0.5 ? this : other;
  }
}

/// 读当前色板：`Theme.of(context).dshColors`。
///
/// **拿不到就退深色**（`Theme.of(context).extension<DshColorTokens>()`
/// 在没挂扩展时返回 null）：深色是默认套，而"取不到色板"不该让界面崩。
/// 这不是静默兜底 —— 装配点（`main.dart`）一定挂扩展，走到这里只可能是
/// 测试里忘了挂 theme。
extension DshColorTokensContext on BuildContext {
  DshColorTokens get dshColors =>
      Theme.of(this).extension<DshColorTokens>() ?? const DshColorTokens.dark();
}
