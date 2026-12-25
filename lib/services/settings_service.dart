import 'package:shared_preferences/shared_preferences.dart';
import '../models/settings.dart';
import 'telemetry/telemetry_service.dart';

/// Service for managing app settings using SharedPreferences.
class SettingsService {
  static final SettingsService _instance = SettingsService._internal();
  factory SettingsService() => _instance;
  SettingsService._internal();

  static const String _themeKey = 'theme';
  static const String _colorSchemeKey = 'colorScheme';
  static const String _fontFamilyKey = 'fontFamily';
  static const String _fontWeightKey = 'fontWeight';
  static const String _fontSizeKey = 'fontSize';
  static const String _paddingKey = 'padding';
  static const String _languageKey = 'language';
  static const String _welcomeKey = 'welcomeCompleted';
  static const String _automaticUpdateChecksKey = 'automaticUpdateChecks';
  static const String _notificationsEnabledKey = 'notificationsEnabled';
  static const String _notificationsSetupCompletedKey =
      'notificationsSetupCompleted';
  static const String _showSearchHistoryKey = 'showSearchHistory';

  /// Initialize SharedPreferences instance.
  Future<SharedPreferences> get prefs async {
    return SharedPreferences.getInstance();
  }

  /// Get app settings.
  Future<AppSettings> getSettings() async {
    try {
      final p = await prefs;
      final savedFontFamily = p.getString(_fontFamilyKey);
      final savedFontSize = p.getInt(_fontSizeKey);
      final savedPadding = p.getInt(_paddingKey);
      return AppSettings(
        theme: ThemePreference.fromString(p.getString(_themeKey) ?? 'system'),
        colorScheme: ColorSchemePreference.fromString(
          p.getString(_colorSchemeKey),
        ),
        language: p.getString(_languageKey) == 'en' ? 'en' : 'ar',
        fontFamily:
            savedFontFamily != null &&
                AppSettings.validFontFamilies.contains(savedFontFamily)
            ? savedFontFamily
            : AppSettings.defaults.fontFamily,
        fontWeight: FontWeightPreference.fromString(
          p.getString(_fontWeightKey) ?? 'bold',
        ),
        fontSize:
            savedFontSize != null &&
                AppSettings.validFontSizes.contains(savedFontSize)
            ? savedFontSize
            : AppSettings.defaults.fontSize,
        padding:
            savedPadding != null &&
                AppSettings.validPaddingValues.contains(savedPadding)
            ? savedPadding
            : AppSettings.defaults.padding,
        automaticUpdateChecks: p.getBool(_automaticUpdateChecksKey) ?? true,
        notificationsEnabled: p.getBool(_notificationsEnabledKey) ?? true,
        showSearchHistory: p.getBool(_showSearchHistoryKey) ?? true,
      );
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.getSettings');
      // Return default settings on error
      return AppSettings.defaults;
    }
  }

  Future<bool> hasCompletedWelcome() async {
    try {
      return (await prefs).getBool(_welcomeKey) ?? false;
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.hasCompletedWelcome');
      return false;
    }
  }

  Future<bool> completeWelcome() async {
    try {
      return await (await prefs).setBool(_welcomeKey, true);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.completeWelcome');
      return false;
    }
  }

  Future<bool> hasCompletedNotificationsSetup() async {
    try {
      return (await prefs).getBool(_notificationsSetupCompletedKey) ?? false;
    } catch (error, stack) {
      TelemetryService.report(
        error,
        stack,
        'settings.hasCompletedNotificationsSetup',
      );
      return false;
    }
  }

  Future<bool> completeNotificationsSetup({required bool enabled}) async {
    try {
      final p = await prefs;
      final savedEnabled = await p.setBool(_notificationsEnabledKey, enabled);
      final savedCompleted = await p.setBool(
        _notificationsSetupCompletedKey,
        true,
      );
      return savedEnabled && savedCompleted;
    } catch (error, stack) {
      TelemetryService.report(
        error,
        stack,
        'settings.completeNotificationsSetup',
      );
      return false;
    }
  }

  Future<bool> updateLanguage(String language) async {
    try {
      return await (await prefs).setString(_languageKey, language);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.updateLanguage');
      return false;
    }
  }

  Future<bool> updateAutomaticUpdateChecks(bool enabled) async {
    try {
      return await (await prefs).setBool(_automaticUpdateChecksKey, enabled);
    } catch (error, stack) {
      TelemetryService.report(
        error,
        stack,
        'settings.updateAutomaticUpdateChecks',
      );
      return false;
    }
  }

  Future<bool> updateShowSearchHistory(bool enabled) async {
    try {
      return await (await prefs).setBool(_showSearchHistoryKey, enabled);
    } catch (error, stack) {
      TelemetryService.report(
        error,
        stack,
        'settings.updateShowSearchHistory',
      );
      return false;
    }
  }

  Future<bool> updateNotificationsEnabled(bool enabled) async {
    try {
      return await (await prefs).setBool(_notificationsEnabledKey, enabled);
    } catch (error, stack) {
      TelemetryService.report(
        error,
        stack,
        'settings.updateNotificationsEnabled',
      );
      return false;
    }
  }

  /// Update theme setting.
  Future<bool> updateTheme(ThemePreference theme) async {
    try {
      final p = await prefs;
      return await p.setString(_themeKey, theme.toDbString());
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.updateTheme');
      return false;
    }
  }

  Future<bool> updateColorScheme(ColorSchemePreference scheme) async {
    try {
      return await (await prefs).setString(_colorSchemeKey, scheme.name);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.updateColorScheme');
      return false;
    }
  }

  /// Update font family setting.
  Future<bool> updateFontFamily(String fontFamily) async {
    try {
      final p = await prefs;
      return await p.setString(_fontFamilyKey, fontFamily);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.updateFontFamily');
      return false;
    }
  }

  /// Update font weight setting.
  Future<bool> updateFontWeight(FontWeightPreference fontWeight) async {
    try {
      final p = await prefs;
      return await p.setString(_fontWeightKey, fontWeight.toDbString());
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.updateFontWeight');
      return false;
    }
  }

  /// Update font size setting.
  Future<bool> updateFontSize(int fontSize) async {
    try {
      final p = await prefs;
      return await p.setInt(_fontSizeKey, fontSize);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.updateFontSize');
      return false;
    }
  }

  /// Update padding setting.
  Future<bool> updatePadding(int padding) async {
    try {
      final p = await prefs;
      return await p.setInt(_paddingKey, padding);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.updatePadding');
      return false;
    }
  }

  /// Save all settings at once.
  Future<bool> saveSettings(AppSettings settings) async {
    try {
      final p = await prefs;
      final results = [
        await p.setString(_themeKey, settings.theme.toDbString()),
        await p.setString(_colorSchemeKey, settings.colorScheme.name),
        await p.setString(_languageKey, settings.language == 'en' ? 'en' : 'ar'),
        await p.setString(_fontFamilyKey, settings.fontFamily),
        await p.setString(_fontWeightKey, settings.fontWeight.toDbString()),
        await p.setInt(_fontSizeKey, settings.fontSize),
        await p.setInt(_paddingKey, settings.padding),
        await p.setBool(
          _automaticUpdateChecksKey,
          settings.automaticUpdateChecks,
        ),
        await p.setBool(_notificationsEnabledKey, settings.notificationsEnabled),
        await p.setBool(_showSearchHistoryKey, settings.showSearchHistory),
      ];
      return results.every((saved) => saved);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.saveSettings');
      return false;
    }
  }

  /// Reset all settings to defaults.
  Future<bool> resetSettings() async {
    try {
      final saved = await saveSettings(AppSettings.defaults);
      return saved;
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'settings.resetSettings');
      return false;
    }
  }
}
