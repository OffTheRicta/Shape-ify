import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'ui/launch_sequence.dart';
import 'ui/guided_home.dart';
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const RoundhoundApp());
}
class RoundhoundApp extends StatelessWidget {
  const RoundhoundApp({super.key});
  static const _surface = Color(0xff171b26);
  static const _launchPalette = [
    Color(0xffff1e92), Color(0xff267dff), Color(0xff27cfff),
    Color(0xff0bff56), Color(0xffe3ff27), Color(0xfff38b0f),
    Color(0xffa30af3), Color(0xff3c37f3), Color(0xff2ff3be),
    Color(0xff99f323), Color(0xffd8d003), Color(0xffc45b05),
  ];
  static final _launchAccent = _launchPalette[Random().nextInt(_launchPalette.length)];
  static final _colorScheme = _launchColors();
  static const _buttonRadius = BorderRadius.all(Radius.circular(12));

  static ColorScheme _launchColors() {
    final surfaceLuminance = _surface.computeLuminance();
    var primary = _launchAccent;
    // Keep text and controls readable on the dark surface, including the
    // darkest swatches. Raise their tone only as far as contrast requires.
    final hsl = HSLColor.fromColor(primary);
    var tone = hsl.lightness;
    while ((primary.computeLuminance() + .05) / (surfaceLuminance + .05) < 4.5) {
      tone = min(1.0, tone + .01);
      primary = hsl.withLightness(tone).toColor();
    }
    return ColorScheme.fromSeed(
      seedColor: _launchAccent,
      brightness: Brightness.dark,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    ).copyWith(
      primary: primary,
      onPrimary: Colors.black,
      surface: _surface,
      onSurface: const Color(0xffedf1fa),
      onSurfaceVariant: const Color(0xffb9c5d8),
      outline: const Color(0xff586b89),
    );
  }

  static Color _buttonCenter(Color accent) =>
      Color.lerp(accent, const Color(0xff170a2a), .32)!;

  static Widget _glossyButton(
      BuildContext context, Set<WidgetState> states, Widget? child) {
    if (states.contains(WidgetState.disabled)) {
      return child ?? const SizedBox.shrink();
    }
    final pressed = states.contains(WidgetState.pressed);
    final accent = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: _buttonRadius,
        border: Border.all(color: Color.lerp(accent, Colors.white, .28)!),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(accent, Colors.white, pressed ? .10 : .32)!,
            _buttonCenter(accent),
            _buttonCenter(accent),
            Color.lerp(accent, Colors.white, pressed ? .06 : .19)!,
          ],
          stops: const [0, .25, .76, 1],
        ),
      ),
      child: child,
    );
  }

  @override Widget build(BuildContext context) => MaterialApp(
    title: 'Shape-ify',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: _colorScheme,
      scaffoldBackgroundColor: Colors.transparent,
      appBarTheme: const AppBarTheme(backgroundColor: Color(0xE8171B26)),
      cardTheme: const CardThemeData(
        color: Color(0xff111e31),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: const Color(0xff101c30),
          foregroundColor: _colorScheme.onSurface,
          side: const BorderSide(color: Color(0xff334361)),
          shape: const RoundedRectangleBorder(borderRadius: _buttonRadius),
          minimumSize: const Size(48, 44),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: _buttonRadius),
          ),
          minimumSize: const WidgetStatePropertyAll(Size(48, 44)),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return null;
            final luminance = _buttonCenter(_colorScheme.primary).computeLuminance();
            return luminance > .179 ? Colors.black : Colors.white;
          }),
          backgroundBuilder: _glossyButton,
        ),
      ),
    ),
    builder: (context, child) => LaunchSequence(child: child),
    home: const GuidedHome());
}
