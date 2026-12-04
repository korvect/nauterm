import 'package:material_ui/material_ui.dart';

abstract final class NautermFontSizes {
  static const double labelSmall = 11;
  static const double labelMedium = 12;
  static const double body = 13;
  static const double labelLarge = body;
  static const double bodyLarge = 14;
  static const double titleSmall = 15;
  static const double titleMedium = 16;
}

abstract final class NautermFontWeights {
  static const FontWeight regular = FontWeight.w400;
  static const FontWeight medium = FontWeight.w500;
  static const FontWeight semibold = FontWeight.w500;
  static const FontWeight bold = FontWeight.w600;
}

abstract final class NautermTextStyles {
  static const body = TextStyle(
    fontSize: NautermFontSizes.body,
    fontWeight: NautermFontWeights.regular,
  );
}
