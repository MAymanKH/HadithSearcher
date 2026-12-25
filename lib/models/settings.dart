import 'package:flutter/material.dart';

/// App settings for theme and hadith display preferences.
class AppSettings {
  final ThemePreference theme;
  final ColorSchemePreference colorScheme;
  final String language;
  final String fontFamily;
  final FontWeightPreference fontWeight;
  final int fontSize;
  final int padding;
  final bool automaticUpdateChecks;
  final bool notificationsEnabled;
  final bool showSearchHistory;

  const AppSettings({
    this.theme = ThemePreference.system,
    this.colorScheme = ColorSchemePreference.classic,
    this.language = 'ar',
    this.fontFamily = 'Roboto',
    this.fontWeight = FontWeightPreference.bold,
    this.fontSize = 20,
    this.padding = 10,
    this.automaticUpdateChecks = true,
    this.notificationsEnabled = true,
    this.showSearchHistory = true,
  });

  /// Creates settings from database row.
  factory AppSettings.fromDatabase(Map<String, dynamic> row) {
    return AppSettings(
      theme: ThemePreference.fromString(row['theme'] ?? 'system'),
      colorScheme: ColorSchemePreference.fromString(row['colorScheme']),
      language: row['language'] == 'en' ? 'en' : 'ar',
      fontFamily: row['fontfamily'] ?? 'Roboto',
      fontWeight: FontWeightPreference.fromString(row['fontweight'] ?? 'bold'),
      fontSize: row['fontsize'] ?? 20,
      padding: row['padding'] ?? 10,
    );
  }

  /// Creates settings from a backup JSON map.
  factory AppSettings.fromJson(
    Map<String, dynamic> json, {
    List<String> validFontFamilies = const [],
    List<int> validFontSizes = const [],
    List<int> validPaddingValues = const [],
  }) {
    final rawFontFamily = json['fontFamily'];
    final fontFamily =
        rawFontFamily is String &&
            (validFontFamilies.isEmpty ||
                validFontFamilies.contains(rawFontFamily))
        ? rawFontFamily
        : defaults.fontFamily;
    final rawFontSize = json['fontSize'];
    final fontSize =
        rawFontSize is int &&
            (validFontSizes.isEmpty || validFontSizes.contains(rawFontSize))
        ? rawFontSize
        : defaults.fontSize;
    final rawPadding = json['padding'];
    final padding =
        rawPadding is int &&
            (validPaddingValues.isEmpty ||
                validPaddingValues.contains(rawPadding))
        ? rawPadding
        : defaults.padding;

    return AppSettings(
      theme: ThemePreference.fromString(
        json['theme'] is String ? json['theme'] as String : 'system',
      ),
      colorScheme: ColorSchemePreference.fromString(
        json['colorScheme'] is String ? json['colorScheme'] as String : null,
      ),
      language: json['language'] == 'en' ? 'en' : 'ar',
      fontFamily: fontFamily,
      fontWeight: FontWeightPreference.fromString(
        json['fontWeight'] is String ? json['fontWeight'] as String : 'bold',
      ),
      fontSize: fontSize,
      padding: padding,
      automaticUpdateChecks: json['automaticUpdateChecks'] is bool
          ? json['automaticUpdateChecks'] as bool
          : defaults.automaticUpdateChecks,
      notificationsEnabled: json['notificationsEnabled'] is bool
          ? json['notificationsEnabled'] as bool
          : defaults.notificationsEnabled,
      showSearchHistory: json['showSearchHistory'] is bool
          ? json['showSearchHistory'] as bool
          : defaults.showSearchHistory,
    );
  }

  Map<String, Object?> toJson() => {
    'theme': theme.toDbString(),
    'colorScheme': colorScheme.name,
    'language': language,
    'fontFamily': fontFamily,
    'fontWeight': fontWeight.toDbString(),
    'fontSize': fontSize,
    'padding': padding,
    'automaticUpdateChecks': automaticUpdateChecks,
    'notificationsEnabled': notificationsEnabled,
    'showSearchHistory': showSearchHistory,
  };

  /// Default settings.
  static const AppSettings defaults = AppSettings();

  /// Supported reading font families.
  static const List<String> validFontFamilies = [
    'Roboto',
    'Cairo',
    'Tajawal',
    'Noto Naskh Arabic',
    'Amiri',
    'Lateef',
    'Gulzar',
    'Aref Ruqaa',
    'Reem Kufi',
  ];

  /// Supported reading font sizes.
  static const List<int> validFontSizes = [10, 20, 30, 40, 50];

  /// Supported reading padding values.
  static const List<int> validPaddingValues = [5, 10, 15, 20, 25, 30];

  /// Flutter ThemeMode based on preference.
  ThemeMode get themeMode => theme.toThemeMode();

  /// Flutter FontWeight based on preference.
  FontWeight get flutterFontWeight => fontWeight.toFontWeight();

  /// EdgeInsets based on padding value.
  EdgeInsets get paddingInsets => EdgeInsets.all(padding.toDouble());

  Map<String, Object> toTelemetryProperties() => {
    'theme': theme.name,
    'color_scheme': colorScheme.name,
    'language': language,
    'font_family': fontFamily,
    'font_weight': fontWeight.name,
    'font_size': fontSize,
    'padding': padding,
    'automatic_update_checks': automaticUpdateChecks,
    'notifications_enabled': notificationsEnabled,
    'show_search_history': showSearchHistory,
  };

  /// Creates a copy with updated values.
  AppSettings copyWith({
    ThemePreference? theme,
    ColorSchemePreference? colorScheme,
    String? language,
    String? fontFamily,
    FontWeightPreference? fontWeight,
    int? fontSize,
    int? padding,
    bool? automaticUpdateChecks,
    bool? notificationsEnabled,
    bool? showSearchHistory,
  }) {
    return AppSettings(
      theme: theme ?? this.theme,
      colorScheme: colorScheme ?? this.colorScheme,
      language: language ?? this.language,
      fontFamily: fontFamily ?? this.fontFamily,
      fontWeight: fontWeight ?? this.fontWeight,
      fontSize: fontSize ?? this.fontSize,
      padding: padding ?? this.padding,
      automaticUpdateChecks:
          automaticUpdateChecks ?? this.automaticUpdateChecks,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      showSearchHistory: showSearchHistory ?? this.showSearchHistory,
    );
  }
}

/// Theme preference enum.
enum ThemePreference {
  system,
  light,
  dark;

  /// Converts string from database to enum.
  static ThemePreference fromString(String value) {
    switch (value) {
      case 'light':
        return ThemePreference.light;
      case 'dark':
        return ThemePreference.dark;
      default:
        return ThemePreference.system;
    }
  }

  /// Converts to string for database storage.
  String toDbString() {
    switch (this) {
      case ThemePreference.light:
        return 'light';
      case ThemePreference.dark:
        return 'dark';
      case ThemePreference.system:
        return 'system';
    }
  }

  /// Converts to Flutter ThemeMode.
  ThemeMode toThemeMode() {
    switch (this) {
      case ThemePreference.light:
        return ThemeMode.light;
      case ThemePreference.dark:
        return ThemeMode.dark;
      case ThemePreference.system:
        return ThemeMode.system;
    }
  }
}

/// Font weight preference enum.
enum FontWeightPreference {
  normal,
  bold;

  /// Converts string from database to enum.
  static FontWeightPreference fromString(String value) {
    switch (value) {
      case 'bold':
        return FontWeightPreference.bold;
      default:
        return FontWeightPreference.normal;
    }
  }

  /// Converts to string for database storage.
  String toDbString() {
    switch (this) {
      case FontWeightPreference.normal:
        return 'normal';
      case FontWeightPreference.bold:
        return 'bold';
    }
  }

  /// Converts to Flutter FontWeight.
  FontWeight toFontWeight() {
    switch (this) {
      case FontWeightPreference.normal:
        return FontWeight.normal;
      case FontWeightPreference.bold:
        return FontWeight.bold;
    }
  }
}

/// Palette choice is independent of the system/light/dark preference.
enum ColorSchemePreference {
  classic,
  sepia,
  slate,
  forest,
  highContrast,
  lavender,
  rose,
  ocean,
  amber,
  graphite;

  static ColorSchemePreference fromString(String? value) => values.firstWhere(
    (scheme) => scheme.name == value,
    orElse: () => classic,
  );
}
