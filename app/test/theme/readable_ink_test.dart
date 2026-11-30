import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/theme/app_theme.dart';

void main() {
  test('a light accent on a white badge is darkened until it reads (7:1)', () {
    for (final Color accent in const <Color>[Color(0xFF3EE5D3), Color(0xFFA3E635), Color(0xFFFFEB3B), Color(0xFFFF9500)]) {
      final Color ink = readableInk(accent, Colors.white);
      expect(contrastRatio(ink, Colors.white), greaterThanOrEqualTo(7));
    }
  });

  test('a color that already reads is left alone', () {
    const Color dark = Color(0xFF14532D);
    expect(readableInk(dark, Colors.white), dark);
  });

  test('on a dark background it lightens instead', () {
    final Color ink = readableInk(const Color(0xFF1E3A8A), const Color(0xFF2A2D33));
    expect(contrastRatio(ink, const Color(0xFF2A2D33)), greaterThanOrEqualTo(7));
  });

  test('secondary text meets 7:1 on the night and day sheets', () {
    expect(contrastRatio(AppColors.nightMuted, AppColors.nightSurface), greaterThanOrEqualTo(7));
    expect(contrastRatio(AppColors.iceMuted, AppColors.iceSurface), greaterThanOrEqualTo(7));
  });
}
