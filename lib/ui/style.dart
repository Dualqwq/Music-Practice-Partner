import 'package:flutter/material.dart';

const paper = Color(0xFFF7F5F0);
const ink = Color(0xFF1B3634);
const muted = Color(0xFF596E68);
const line = Color(0xFFDEDCD3);
const accent = Color(0xFFAC482E);
const sea = Color(0xFF235951);
const pale = Color(0xFFE7EFEB);
const card = Color(0xFFFFFEFA);
const signal = Color(0xFFC9E6A4);
const trackColors = [
  Color(0xFFA7442B),
  Color(0xFF28695D),
  Color(0xFF655397),
  Color(0xFF916225),
  Color(0xFF35698F),
];

TextStyle mono(
  double size, {
  Color color = ink,
  FontWeight weight = FontWeight.w600,
}) => TextStyle(
  fontFamily: 'monospace',
  fontFamilyFallback: const ['Consolas', 'Roboto Mono', 'Microsoft YaHei'],
  color: color,
  fontSize: size,
  fontWeight: weight,
  fontFeatures: const [FontFeature.tabularFigures()],
);

ThemeData appTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: sea,
    primary: sea,
    secondary: accent,
    surface: card,
    onSurface: ink,
    outline: line,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: paper,
    useMaterial3: true,
    fontFamilyFallback: const [
      'Microsoft YaHei UI',
      'Microsoft YaHei',
      'Noto Sans CJK SC',
      'sans-serif',
    ],
    dividerColor: line,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: const BorderSide(color: line),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: card,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: line),
      ),
    ),
    chipTheme: const ChipThemeData(
      side: BorderSide(color: line),
      checkmarkColor: sea,
      selectedColor: pale,
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
    ),
  );
}

Widget panel(
  Widget child, {
  EdgeInsets padding = const EdgeInsets.all(20),
  Color color = card,
}) => Container(
  decoration: BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(18),
    border: Border.all(color: line),
  ),
  padding: padding,
  child: child,
);
Widget heading(String title, {IconData? icon, Widget? trailing}) => Row(
  children: [
    if (icon != null) ...[
      Icon(icon, size: 20, color: sea),
      const SizedBox(width: 8),
    ],
    Expanded(
      child: Text(
        title,
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 17,
          color: ink,
        ),
      ),
    ),
    ?trailing,
  ],
);
Widget pageTitle(String title, String hint, {Widget? action}) => LayoutBuilder(
  builder: (context, box) {
    final wording = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: box.maxWidth < 520 ? 28 : 33,
            fontWeight: FontWeight.w800,
            color: ink,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 7),
        Text(
          hint,
          style: const TextStyle(fontSize: 14, color: muted, height: 1.5),
        ),
      ],
    );
    if (action == null) return wording;
    if (box.maxWidth < 500) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [wording, const SizedBox(height: 13), action],
      );
    }
    return Row(
      children: [
        Expanded(child: wording),
        const SizedBox(width: 12),
        action,
      ],
    );
  },
);
void tell(BuildContext context, Object error) {
  final message = error is FormatException ? error.message : error.toString();
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
