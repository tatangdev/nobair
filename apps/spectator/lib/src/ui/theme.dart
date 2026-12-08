// SPDX-License-Identifier: GPL-2.0-or-later
/// Design tokens from the Figma file "FPV Spectator – UX", the Nobair design (draft 3).
/// Colour roles: canvas for video, surface for sheets/drawers, raised + 1 px
/// border for cards/cells/inputs, one sky-blue accent for selection and
/// primary actions, green/amber/red only for status.
library;

import 'package:flutter/material.dart';

abstract final class C {
  static const canvas = Color(0xFF000000);
  static const surface = Color(0xFF121417);
  static const raised = Color(0xFF1C1F24);
  static const border = Color(0xFF2A2E35);
  static const borderStrong = Color(0xFF3A404A);
  static const text = Color(0xFFF2F4F7);
  static const text2 = Color(0xFF9AA3AE);
  static const text3 = Color(0xFF6B7380);
  static const live = Color(0xFF3DDC84);
  static const warn = Color(0xFFFFC857);
  static const error = Color(0xFFFF6B5B);
  static const off = Color(0xFF6B7380);
  static const accent = Color(0xFF5FC7FF);
  static const accentSubtle = Color(0xFF14293A);
  static const onAccent = Color(0xFF0A0B0D);
  static const selected = Color(0xFFF2F4F7);
  static const hdzero = Color(0xFFB794F6);
  static const overlay = Color(0x99000000); // black 60 % on video
}

/// Interface text uses the platform font (SF Pro on macOS); data uses mono.
abstract final class T {
  static const _mono = 'Menlo';
  static const _monoFallback = ['SF Mono', 'Monaco', 'Courier'];
  static const overlay = TextStyle(
    fontSize: 34,
    height: 40 / 34,
    fontWeight: FontWeight.w600,
    color: C.text,
  );
  static const section = TextStyle(
    fontSize: 17,
    height: 22 / 17,
    fontWeight: FontWeight.w600,
    color: C.text,
  );
  static const window = TextStyle(
    fontSize: 15,
    height: 20 / 15,
    fontWeight: FontWeight.w600,
    color: C.text,
  );
  static const body = TextStyle(fontSize: 14, height: 20 / 14, color: C.text);
  static const bodyEm = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w500,
    color: C.text,
  );
  static const label = TextStyle(
    fontSize: 13,
    height: 16 / 13,
    fontWeight: FontWeight.w500,
    color: C.text,
  );
  static const caption = TextStyle(
    fontSize: 12,
    height: 16 / 12,
    color: C.text2,
  );
  static const monoStrong = TextStyle(
    fontFamily: _mono,
    fontFamilyFallback: _monoFallback,
    fontSize: 16,
    height: 20 / 16,
    fontWeight: FontWeight.w700,
    color: C.text,
  );
  static const mono = TextStyle(
    fontFamily: _mono,
    fontFamilyFallback: _monoFallback,
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    color: C.text,
  );
  static const monoValue = TextStyle(
    fontFamily: _mono,
    fontFamilyFallback: _monoFallback,
    fontSize: 12,
    height: 16 / 12,
    color: C.text,
  );
  static const monoBadge = TextStyle(
    fontFamily: _mono,
    fontFamilyFallback: _monoFallback,
    fontSize: 11,
    height: 14 / 11,
    fontWeight: FontWeight.w500,
    color: C.text,
  );
}

abstract final class R {
  static const badge = 6.0;
  static const segment = 7.0;
  static const button = 8.0;
  static const track = 9.0;
  static const card = 10.0;
}

ThemeData buildTheme() {
  final base = ThemeData(
    brightness: Brightness.dark,
    colorScheme: const ColorScheme.dark(
      primary: C.accent,
      onPrimary: C.onAccent,
      surface: C.surface,
      onSurface: C.text,
      error: C.error,
    ),
    scaffoldBackgroundColor: C.canvas,
    useMaterial3: true,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: C.text, displayColor: C.text),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: C.canvas,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(R.button),
        borderSide: const BorderSide(color: C.borderStrong),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(R.button),
        borderSide: const BorderSide(color: C.borderStrong),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(R.button),
        borderSide: const BorderSide(color: C.accent),
      ),
      labelStyle: T.label.copyWith(color: C.text2),
      helperStyle: T.caption.copyWith(color: C.text3),
    ),
    dividerColor: C.border,
    tooltipTheme: const TooltipThemeData(
      decoration: BoxDecoration(
        color: C.raised,
        borderRadius: BorderRadius.all(Radius.circular(6)),
      ),
      textStyle: T.caption,
    ),
  );
}
