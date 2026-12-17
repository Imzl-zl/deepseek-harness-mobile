/// App 内的字号倍率档位，乘在系统 `TextScaler` 上。
///
/// 三档文字角色基准在 `theme/dsh_type.dart`；这里唯一管理的事实是四档全局倍率，
/// 保证系统字号与 App 倍率只由 `MediaQuery.textScaler` 同比组合。
/// 两层缩放的取舍见 `.agents/notes/implemented/2026-10-22-type-scale-two-layers.md`。
library;

/// **界面字号**档位（App 内的倍率，叠在系统字号之上）。
///
/// 上限 1.3 是实测定的：系统 1.5 时顶栏标题已开始省略、输入框占 1/5 屏；
/// 1.3 在有工具卡 / 代码块 / diff 的会话上仍然舒服（`shots-2026-10-22/sc-1_3-session.png`）。
/// 与系统字号叠加后再整体 clamp 到 2.0（系统 2.0 实测不溢出，只是挤）。
const List<double> kUiScaleSteps = <double>[0.9, 1.0, 1.15, 1.3];

/// 四档的名字（设置行直接用它）。
const List<String> kUiScaleLabels = <String>['较小', '标准', '较大', '特大'];

/// 默认档的下标（`1.0`）。
const int kUiScaleDefaultIndex = 1;
