/// 主题模式与亮暗的真值（`model/theme_mode.dart`）。
///
/// ## 这一组守什么
///
/// 2026-10-19 用户原话："对了还有暗浅色主题设置"。DSH 的
/// `design-platform.css` 一上来就有两套（浅色是 `:root`、深色是覆盖块），
/// 我们原先只落了深色；这一组守补齐之后的**三档语义**：
///
/// 1. **三档各自解析出确定的亮暗**（"跟随系统"用系统那个，不猜）；
/// 2. **显式选了浅/深时，系统变化不覆盖它**（DSH 的 manual 优先）；
/// 3. **盘上读回认不出的值退回"跟随系统"**（不猜、不崩）；
/// 4. **同一档重复切是空操作**（不通知、不落盘）；
/// 5. **浅色套的 token 与深色套不是简单反转** —— 层级靠描边不靠底色，
///    所以浅色下三个 layer 同值是有意为之（这条由 `DshColorTokens` 钉）。
library;

import 'package:dsh_mobile/model/theme_mode.dart';
import 'package:dsh_mobile/theme/dsh_colors.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrastRatio(Color foreground, Color background) {
  final luminances = [
    foreground.computeLuminance(),
    background.computeLuminance(),
  ]..sort();
  return (luminances.last + 0.05) / (luminances.first + 0.05);
}

void main() {
  group('三档解析成确定的亮暗', () {
    test('跟随系统：用系统那一档', () {
      final c = ThemeController.restore(
        null,
        systemBrightness: Brightness.light,
      );
      expect(c.mode, DshThemeMode.system);
      expect(c.brightness, Brightness.light);
    });

    test('跟随系统 + 读不到系统亮暗：退深色（不猜）', () {
      final c = ThemeController.restore(null);
      expect(c.brightness, Brightness.dark);
    });

    test('显式浅色：无视系统', () {
      final c = ThemeController.restore(
        DshThemeMode.light.wire,
        systemBrightness: Brightness.dark,
      );
      expect(c.brightness, Brightness.light);
    });

    test('显式深色：无视系统', () {
      final c = ThemeController.restore(
        DshThemeMode.dark.wire,
        systemBrightness: Brightness.light,
      );
      expect(c.brightness, Brightness.dark);
    });
  });

  group('盘上读回', () {
    test('认不出的值退回"跟随系统"', () {
      final c = ThemeController.restore('nonsense-mode');
      expect(c.mode, DshThemeMode.system);
    });

    test('空值同样退回默认', () {
      final c = ThemeController.restore('');
      expect(c.mode, DshThemeMode.system);
    });

    test('落盘字面量往返', () {
      for (final mode in DshThemeMode.values) {
        expect(DshThemeMode.fromWire(mode.wire), mode);
      }
    });
  });

  group('系统变化', () {
    test('跟随系统档下跟着变', () {
      final c = ThemeController.restore(
        null,
        systemBrightness: Brightness.dark,
      );
      var notified = 0;
      c.addListener(() => notified += 1);
      c.onSystemBrightness(Brightness.light);
      expect(c.brightness, Brightness.light);
      expect(notified, 1, reason: '亮暗真的变了才通知');
    });

    test('显式选了浅/深时忽略系统变化（manual 优先）', () {
      final c = ThemeController.restore(
        DshThemeMode.dark.wire,
        systemBrightness: Brightness.dark,
      );
      var notified = 0;
      c.addListener(() => notified += 1);
      c.onSystemBrightness(Brightness.light);
      expect(c.brightness, Brightness.dark, reason: '用户显式选的不被覆盖');
      expect(notified, 0, reason: '没变就不通知');
    });

    test('同一个系统亮暗重复报是空操作', () {
      final c = ThemeController.restore(
        null,
        systemBrightness: Brightness.light,
      );
      var notified = 0;
      c.addListener(() => notified += 1);
      c.onSystemBrightness(Brightness.light);
      expect(notified, 0);
    });
  });

  group('切模式', () {
    test('同一档重复切是空操作', () {
      final c = ThemeController.restore(null);
      var notified = 0;
      c.addListener(() => notified += 1);
      c.setMode(DshThemeMode.system);
      expect(notified, 0);
    });

    test('切到浅色并带系统亮暗', () {
      final c = ThemeController.restore(
        null,
        systemBrightness: Brightness.dark,
      );
      c.setMode(DshThemeMode.light, systemBrightness: Brightness.light);
      expect(c.mode, DshThemeMode.light);
      expect(c.brightness, Brightness.light);
    });
  });

  group('浅深主题文字对比度', () {
    test('正文、次要、弱化和说明文字在真实主题表面均达到 4.5:1', () {
      final palettes = [
        (
          name: 'light',
          tokens: const DshColorTokens.light(),
          surfaces: [
            DshLightColors.bgBase,
            DshLightColors.sidebar,
            DshLightColors.layer1,
            DshLightColors.layer2,
            DshLightColors.layer3,
            DshLightColors.bubble,
            DshLightColors.composer,
            DshLightColors.menu,
            DshLightColors.codeBlock,
          ],
        ),
        (
          name: 'dark',
          tokens: const DshColorTokens.dark(),
          surfaces: [
            DshColors.bgBase,
            DshColors.sidebar,
            DshColors.layer1,
            DshColors.layer2,
            DshColors.layer3,
            DshColors.bubble,
            DshColors.composer,
            DshColors.menu,
            DshColors.codeBlock,
          ],
        ),
      ];
      for (final palette in palettes) {
        final labels = {
          'primary': palette.tokens.labelPrimary,
          'secondary': palette.tokens.labelSecondary,
          'tertiary': palette.tokens.labelTertiary,
          'caption': palette.tokens.labelCaption,
        };
        for (final entry in labels.entries) {
          for (final surface in palette.surfaces) {
            expect(
              _contrastRatio(entry.value, surface),
              greaterThanOrEqualTo(4.5),
              reason: '${palette.name} ${entry.key} over $surface',
            );
          }
        }
      }
    });
    test('行内代码冰蓝灰胶囊在浅深主题均达 4.5:1 对比度', () {
      expect(
        _contrastRatio(
          DshLightColors.inlineCodeInk,
          DshLightColors.inlineCodeBg,
        ),
        greaterThanOrEqualTo(4.5),
      );
      // 深色行内代码底色为半透蓝叠在黑曜石画布上，按合成后颜色校验对比度。
      final blendedDarkCodeBg = Color.alphaBlend(
        DshColors.inlineCodeBg,
        DshColors.bgBase,
      );
      expect(
        _contrastRatio(DshColors.inlineCodeInk, blendedDarkCodeBg),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('Crisp Ocean Craft 浅深表面阶梯与分隔线', () {
    test('浅色与深色均具备清晰的三层表面递进', () {
      // 浅色：冰川画布 #F6F7FB → 浮层白卡 #FFFFFF → 抬升 #F0F2F7 → 徽标 #E8ECF4
      expect(DshLightColors.sidebar, isNot(DshLightColors.layer1));
      expect(DshLightColors.layer1, isNot(DshLightColors.layer2));
      expect(DshLightColors.layer2, isNot(DshLightColors.layer3));
      // 深色：黑曜石递进 #0C0E13 → #141720 → #1C202B → #232836
      expect(DshColors.bgBase, isNot(DshColors.layer1));
      expect(DshColors.layer1, isNot(DshColors.layer2));
      expect(DshColors.layer2, isNot(DshColors.layer3));
      // 品牌深海蓝
      expect(DshLightColors.accentBlue, const Color(0xFF3B5BFF));
      expect(DshColors.accentBlue, const Color(0xFF5C7CFA));
    });

    test('浅色的次要文字比深色的次要文字更暗（不是反转）', () {
      final lightLuminance = DshLightColors.labelSecondary.computeLuminance();
      final darkLuminance = DshColors.labelSecondary.computeLuminance();
      expect(lightLuminance, lessThan(darkLuminance));
    });

    test('分隔线：深色叠白、浅色冷墨蓝微透明边', () {
      expect(DshColors.border(0.12), const Color.fromRGBO(255, 255, 255, 0.12));
      expect(
        DshLightColors.border(0.12),
        const Color.fromRGBO(15, 23, 42, 0.12),
      );
    });

    test('两个 ThemeData 都挂着色板扩展', () {
      // UI 经 `context.dshColors` 读当下那一套；只挂一个的话，
      // 另一个亮暗下会读 null 退深色（静默错）。
      expect(
        DshTheme.dark().extension<DshColorTokens>(),
        isA<DshColorTokens>(),
      );
      expect(
        DshTheme.light().extension<DshColorTokens>(),
        isA<DshColorTokens>(),
      );
    });

    test('两个 ThemeData 的色板扩展各带各的亮暗', () {
      final dark = DshTheme.dark().extension<DshColorTokens>()!;
      final light = DshTheme.light().extension<DshColorTokens>()!;
      expect(dark.brightness, Brightness.dark);
      expect(light.brightness, Brightness.light);
      expect(dark.bgBase, isNot(light.bgBase));
    });
  });
}
