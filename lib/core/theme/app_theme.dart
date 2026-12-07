import 'package:flutter/material.dart';

/// 亮/暗主题配置（Material 3，遵循 Apple HIG macOS 规范）
///
/// 设计基调（apple-design skill 审计后的修正版）：
/// - 字号：macOS 文本规范（typography.md › macOS built-in text styles）——
///   正文 13pt、次要文本 11pt、脚注 10pt（此前误用移动端 14/12/10pt）
/// - 控件密度：VisualDensity.adaptivePlatformDensity，桌面端自动紧凑，
///   按钮高度贴近 macOS 28pt 控件标准（accessibility.md › Desktop）
/// - 主色：Teal #0D9488；所有衍生色走 ColorScheme 语义色，不硬编码
///   （color.md › Best practices：Avoid hard-coding system color values）
/// - 过渡：150-200ms ease（桌面端 hover/press 反馈）
class AppTheme {
  AppTheme._();

  /// 主色（Teal 600）
  static const Color seedColor = Color(0xFF0D9488);

  /// 统一圆角（macOS 控件圆角偏小、更克制）
  static const double radiusSm = 6;
  static const double radiusMd = 8;
  static const double radiusLg = 12;

  /// 亮色主题
  static ThemeData get light => _base(Brightness.light).copyWith(
        inputDecorationTheme: _inputTheme(Brightness.light),
      );

  /// 暗色主题
  static ThemeData get dark => _base(Brightness.dark).copyWith(
        inputDecorationTheme: _inputTheme(Brightness.dark),
      );

  /// macOS 文本规范字号（对应 Apple 内建文本样式映射）
  ///
  /// typography.md › macOS built-in text styles：
  /// Body 13 / Callout 12 / Subheadline 11 / Footnote 10 /
  /// Headline 13 bold / Title3 15 / Title2 17 / Title1 22 / LargeTitle 26
  static TextTheme _macOsTextTheme(ColorScheme scheme) {
    final base = ThemeData(brightness: scheme.brightness).textTheme;
    return base.copyWith(
      displayLarge: base.displayLarge?.copyWith(fontSize: 26, height: 1.23),
      displayMedium: base.displayMedium?.copyWith(fontSize: 22, height: 1.18),
      displaySmall: base.displaySmall?.copyWith(fontSize: 17, height: 1.29),
      headlineMedium: base.headlineMedium
          ?.copyWith(fontSize: 17, height: 1.29, fontWeight: FontWeight.w700),
      headlineSmall: base.headlineSmall
          ?.copyWith(fontSize: 15, height: 1.33, fontWeight: FontWeight.w600),
      titleLarge:
          base.titleLarge?.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
      titleMedium:
          base.titleMedium?.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
      titleSmall:
          base.titleSmall?.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
      bodyLarge: base.bodyLarge?.copyWith(fontSize: 13, height: 1.38),
      bodyMedium: base.bodyMedium?.copyWith(fontSize: 13, height: 1.38),
      bodySmall: base.bodySmall?.copyWith(fontSize: 11, height: 1.36),
      labelLarge:
          base.labelLarge?.copyWith(fontSize: 12, fontWeight: FontWeight.w500),
      labelMedium: base.labelMedium?.copyWith(fontSize: 10),
      labelSmall: base.labelSmall?.copyWith(fontSize: 10),
    );
  }

  /// 公共主题骨架：配色 + 组件圆角/形态
  static ThemeData _base(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: brightness,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      // macOS 字号体系（正文 13pt）
      textTheme: _macOsTextTheme(scheme),
      // 桌面端自动紧凑密度（控件更贴近 macOS 原生尺寸）
      visualDensity: VisualDensity.adaptivePlatformDensity,
      // 桌面端字体走系统默认（macOS SF Pro / Windows Segoe UI）
      splashFactory: InkRipple.splashFactory,
      scaffoldBackgroundColor: scheme.surface,
      // ---- 组件主题：统一圆角，克制过渡 ----
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(radiusMd)),
          ),
          // macOS 控件标准高度约 28pt
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          minimumSize: const Size(0, 28),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(radiusMd)),
          ),
          minimumSize: const Size(0, 28),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(radiusMd)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          minimumSize: const Size(0, 28),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(radiusMd)),
          ),
        ),
      ),
      dialogTheme: const DialogThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(radiusLg)),
        ),
      ),
      popupMenuTheme: const PopupMenuThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(radiusMd)),
        ),
      ),
      dropdownMenuTheme: const DropdownMenuThemeData(
        menuStyle: MenuStyle(
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(radiusMd)),
          )),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(radiusMd)),
        ),
      ),
      tooltipTheme: const TooltipThemeData(
        // 半透明黑色圆角背景 + 白色文字（默认无背景色，浅色主题下看不清）
        decoration: BoxDecoration(
          color: Color(0xCC1C1C1E),
          borderRadius: BorderRadius.all(Radius.circular(radiusSm)),
        ),
        textStyle: TextStyle(
          color: Colors.white,
          fontSize: 11,
        ),
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      listTileTheme: const ListTileThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(radiusMd)),
        ),
        visualDensity: VisualDensity(horizontal: 0, vertical: -2),
      ),
      expansionTileTheme: const ExpansionTileThemeData(
        shape: Border(),
        collapsedShape: Border(),
      ),
      // 滑块：主色轨道，全部取自 scheme（不硬编码色值）
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.primary.withValues(alpha: 0.15),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.5),
        space: 1,
        thickness: 1,
      ),
    );
  }

  /// 输入框主题：圆角外边框 + filled 底色，focus 时主色描边
  static InputDecorationTheme _inputTheme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: brightness,
    );
    final border = OutlineInputBorder(
      borderRadius: const BorderRadius.all(Radius.circular(radiusMd)),
      borderSide: BorderSide(color: scheme.outline.withValues(alpha: 0.4)),
    );
    return InputDecorationTheme(
      filled: true,
      fillColor: brightness == Brightness.light
          ? scheme.onSurface.withValues(alpha: 0.03)
          : scheme.onSurface.withValues(alpha: 0.05),
      isDense: true,
      border: border,
      enabledBorder: border,
      focusedBorder: OutlineInputBorder(
        borderRadius: const BorderRadius.all(Radius.circular(radiusMd)),
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    );
  }
}
