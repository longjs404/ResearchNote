import 'package:material_ui/material_ui.dart';

import '../core/model.dart';

const brandBlue = Color(0xFF1F5FC8);

ThemeData buildTheme(Brightness b) {
  final scheme = ColorScheme.fromSeed(seedColor: brandBlue, brightness: b);
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamilyFallback: const [
      'Microsoft YaHei UI',
      'Microsoft YaHei',
      'PingFang SC',
      'Noto Sans CJK SC',
      'sans-serif',
    ],
    visualDensity: VisualDensity.standard,
    cardTheme: const CardThemeData(margin: EdgeInsets.symmetric(vertical: 4), clipBehavior: Clip.antiAlias),
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder(), isDense: true),
    listTileTheme: const ListTileThemeData(contentPadding: EdgeInsets.symmetric(horizontal: 12)),
  );
}

/// 各类记录的颜色和图标（想法用紫色，和别人的发言、会议决定一眼区分开）。
Color kindColor(Kind k, Brightness b) {
  final dark = b == Brightness.dark;
  return switch (k) {
    Kind.note => dark ? const Color(0xFF90A4AE) : const Color(0xFF546E7A),
    Kind.idea => dark ? const Color(0xFFCE93D8) : const Color(0xFF8E24AA),
    Kind.question => dark ? const Color(0xFFFFB74D) : const Color(0xFFE65100),
    Kind.decision => dark ? const Color(0xFF81C784) : const Color(0xFF2E7D32),
    Kind.action => dark ? const Color(0xFF64B5F6) : const Color(0xFF1565C0),
    Kind.answer => dark ? const Color(0xFF4DB6AC) : const Color(0xFF00796B),
    Kind.milestone => dark ? const Color(0xFFF06292) : const Color(0xFFC2185B),
  };
}

IconData kindIcon(Kind k) => switch (k) {
  Kind.note => Icons.notes,
  Kind.idea => Icons.lightbulb_outline,
  Kind.question => Icons.help_outline,
  Kind.decision => Icons.gavel,
  Kind.action => Icons.task_alt,
  Kind.answer => Icons.subdirectory_arrow_right,
  Kind.milestone => Icons.emoji_events_outlined,
};
