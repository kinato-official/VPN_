/*
==============================================================
  core/app_theme.dart — Тёмная тема приложения
==============================================================
*/

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

abstract class AppColors {
  static const bg          = Color(0xFF0A0A0F);
  static const surface     = Color(0xFF12121A);
  static const surfaceHigh = Color(0xFF1C1C28);
  static const border      = Color(0xFF2A2A3C);

  static const accent      = Color(0xFF3B82F6);
  static const accentDim   = Color(0x303B82F6);

  static const connected    = Color(0xFF22C55E);
  static const connectedDim = Color(0x3022C55E);
  static const danger       = Color(0xFFEF4444);
  static const dangerDim    = Color(0x30EF4444);
  static const warning      = Color(0xFFF59E0B);
  static const warningDim   = Color(0x30F59E0B);

  static const textPrimary   = Color(0xFFE2E8F0);
  static const textSecondary = Color(0xFF94A3B8);
  static const textMuted     = Color(0xFF475569);
}

abstract class AppTheme {
  static ThemeData get dark {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: AppColors.bg,
      colorScheme: const ColorScheme.dark(
        brightness: Brightness.dark,
        primary:    AppColors.accent,
        onPrimary:  Colors.white,
        surface:    AppColors.surface,
        onSurface:  AppColors.textPrimary,
        error:      AppColors.danger,
      ),
      textTheme: GoogleFonts.manropeTextTheme(base.textTheme).copyWith(
        displayLarge:  GoogleFonts.manrope(fontSize: 48, fontWeight: FontWeight.w800, color: AppColors.textPrimary, letterSpacing: -2),
        headlineMedium: GoogleFonts.manrope(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        titleLarge:     GoogleFonts.manrope(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
        bodyLarge:      GoogleFonts.manrope(fontSize: 16, fontWeight: FontWeight.w400, color: AppColors.textPrimary, height: 1.6),
        bodyMedium:     GoogleFonts.manrope(fontSize: 14, fontWeight: FontWeight.w400, color: AppColors.textSecondary, height: 1.5),
        bodySmall:      GoogleFonts.manrope(fontSize: 12, fontWeight: FontWeight.w400, color: AppColors.textMuted),
        labelLarge:     GoogleFonts.manrope(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor:       Colors.transparent,
        elevation:             0,
        scrolledUnderElevation: 0,
        centerTitle:           true,
        iconTheme:             const IconThemeData(color: AppColors.textPrimary),
        titleTextStyle:        GoogleFonts.manrope(fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
      ),
      cardTheme: CardThemeData(
        color:     AppColors.surface,
        elevation: 0,
        shape:     RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side:         const BorderSide(color: AppColors.border),
        ),
        margin: EdgeInsets.zero,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: Colors.white,
          elevation:       0,
          shape:           RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          padding:         const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
          textStyle:       GoogleFonts.manrope(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.accent,
          side:            const BorderSide(color: AppColors.accent, width: 1.5),
          shape:           RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          padding:         const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled:          true,
        fillColor:       AppColors.surfaceHigh,
        contentPadding:  const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border:          OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.border)),
        enabledBorder:   OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.border)),
        focusedBorder:   OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.accent, width: 2)),
        errorBorder:     OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.danger)),
        hintStyle:       GoogleFonts.manrope(color: AppColors.textMuted, fontSize: 15),
        labelStyle:      GoogleFonts.manrope(color: AppColors.textSecondary, fontSize: 14),
        errorStyle:      GoogleFonts.manrope(color: AppColors.danger, fontSize: 12),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.surfaceHigh,
        contentTextStyle: GoogleFonts.manrope(color: AppColors.textPrimary, fontSize: 14),
        shape:            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        behavior:         SnackBarBehavior.floating,
      ),
      dividerTheme: const DividerThemeData(color: AppColors.border, thickness: 1, space: 1),
    );
  }
}
