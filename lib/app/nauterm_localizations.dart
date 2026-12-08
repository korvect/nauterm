import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const nautermApplicationName = 'Nauterm';

enum AppLanguage {
  system,
  english,
  simplifiedChinese,
  traditionalChinese,
  traditionalChineseTW,
  traditionalChineseHK,
  traditionalChineseMO;

  static AppLanguage fromString(String? value) {
    return switch (value) {
      'en' => AppLanguage.english,
      'zh-CN' || 'zh' => AppLanguage.simplifiedChinese,
      'zh-Hant' => AppLanguage.traditionalChinese,
      'zh-Hant-TW' => AppLanguage.traditionalChineseTW,
      'zh-Hant-HK' => AppLanguage.traditionalChineseHK,
      'zh-Hant-MO' => AppLanguage.traditionalChineseMO,
      _ => AppLanguage.system,
    };
  }

  String get configValue => switch (this) {
    AppLanguage.system => 'system',
    AppLanguage.english => 'en',
    AppLanguage.simplifiedChinese => 'zh-CN',
    AppLanguage.traditionalChinese => 'zh-Hant',
    AppLanguage.traditionalChineseTW => 'zh-Hant-TW',
    AppLanguage.traditionalChineseHK => 'zh-Hant-HK',
    AppLanguage.traditionalChineseMO => 'zh-Hant-MO',
  };

  Locale? get locale => switch (this) {
    AppLanguage.system => null,
    AppLanguage.english => const Locale('en'),
    AppLanguage.simplifiedChinese => const Locale('zh', 'CN'),
    AppLanguage.traditionalChinese => const Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: 'Hant',
    ),
    AppLanguage.traditionalChineseTW => const Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: 'Hant',
      countryCode: 'TW',
    ),
    AppLanguage.traditionalChineseHK => const Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: 'Hant',
      countryCode: 'HK',
    ),
    AppLanguage.traditionalChineseMO => const Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: 'Hant',
      countryCode: 'MO',
    ),
  };

  String displayName(NautermLocalizations localizations) => switch (this) {
    AppLanguage.system => localizations.tr(
      'settings.general.language.system',
      fallback: 'System Default',
    ),
    AppLanguage.english => localizations.tr('language.english.autonym'),
    AppLanguage.simplifiedChinese => localizations.tr(
      'language.simplifiedChinese.autonym',
    ),
    AppLanguage.traditionalChinese => localizations.tr(
      'language.traditionalChinese.autonym',
    ),
    AppLanguage.traditionalChineseTW => localizations.tr(
      'language.traditionalChineseTW.autonym',
    ),
    AppLanguage.traditionalChineseHK => localizations.tr(
      'language.traditionalChineseHK.autonym',
    ),
    AppLanguage.traditionalChineseMO => localizations.tr(
      'language.traditionalChineseMO.autonym',
    ),
  };
}

AppLanguage appLanguage = AppLanguage.system;
final ValueNotifier<AppLanguage> appLanguageListenable =
    ValueNotifier<AppLanguage>(appLanguage);

void setAppLanguage(AppLanguage value) {
  appLanguage = value;
  appLanguageListenable.value = value;
}

@immutable
class NautermLocalizationPattern {
  const NautermLocalizationPattern(this.expression, this.replacement);

  final RegExp expression;
  final String replacement;

  String? translate(String source) {
    final match = expression.firstMatch(source);
    if (match == null) return null;
    var result = replacement;
    for (var index = 1; index <= match.groupCount; index++) {
      result = result.replaceAll('{$index}', match[index] ?? '');
    }
    return result;
  }
}

class NautermLocalizations {
  const NautermLocalizations(
    this.locale, {
    this.messages = const {},
    this.patterns = const [],
    this.keysByEnglishFallback = const {},
  });

  final Locale locale;
  final Map<String, String> messages;
  final List<NautermLocalizationPattern> patterns;
  final Map<String, String> keysByEnglishFallback;

  static NautermLocalizations current = const NautermLocalizations(
    Locale('en'),
  );

  static const supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh', 'CN'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: 'Hant',
      countryCode: 'TW',
    ),
    Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: 'Hant',
      countryCode: 'HK',
    ),
    Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: 'Hant',
      countryCode: 'MO',
    ),
  ];

  static const LocalizationsDelegate<NautermLocalizations> delegate =
      _NautermLocalizationsDelegate();
  static final Map<String, NautermLocalizations> _loaded = {};

  static const _englishAsset = 'assets/i18n/en.json';

  static List<String> _assetsFor(Locale locale) {
    if (locale.languageCode != 'zh') return const [_englishAsset];
    final script = locale.scriptCode?.toLowerCase();
    final region = locale.countryCode?.toLowerCase();
    final isTraditional =
        script == 'hant' ||
        (script != 'hans' &&
            (region == 'tw' || region == 'hk' || region == 'mo'));
    if (!isTraditional) return const ['assets/i18n/zh_CN.json', _englishAsset];
    return [
      if (region == 'tw' || region == 'hk' || region == 'mo')
        'assets/i18n/zh_Hant_${region!.toUpperCase()}.json',
      'assets/i18n/zh_Hant.json',
      _englishAsset,
    ];
  }

  static String _cacheKey(Locale locale) => _assetsFor(locale).join('|');

  static NautermLocalizations? cached(Locale locale) =>
      _loaded[_cacheKey(locale)];

  static NautermLocalizations of(BuildContext context) {
    return Localizations.of<NautermLocalizations>(
          context,
          NautermLocalizations,
        ) ??
        current;
  }

  String tr(
    String key, {
    String? fallback,
    Map<String, Object?> args = const {},
  }) {
    if (locale.languageCode == 'en' && fallback != null) {
      return _interpolateLocalizationArgs(fallback, args, includeAppName: true);
    }
    final resolvedKey = messages.containsKey(key)
        ? key
        : keysByEnglishFallback[key];
    final exact = resolvedKey == null ? null : messages[resolvedKey];
    if (exact != null) {
      return _interpolateLocalizationArgs(exact, args, includeAppName: true);
    }
    for (final pattern in patterns) {
      final translated = pattern.translate(key);
      if (translated != null) {
        return _interpolateLocalizationArgs(translated, args);
      }
    }
    return _interpolateLocalizationArgs(
      fallback ?? key,
      args,
      includeAppName: fallback != null,
    );
  }

  static Future<NautermLocalizations> load(Locale locale) async {
    final assets = _assetsFor(locale);
    final loaded = await Future.wait(assets.map(rootBundle.loadString));
    final englishIndex = assets.indexOf(_englishAsset);
    final localized = <String>[
      for (var index = 0; index < assets.length; index++)
        if (index != englishIndex) loaded[index],
    ];
    return parse(
      locale,
      localized.isEmpty ? loaded[englishIndex] : localized.first,
      fallbackJsons: localized.skip(1).toList(growable: false),
      englishJson: loaded[englishIndex],
    );
  }

  @visibleForTesting
  static NautermLocalizations parse(
    Locale locale,
    String localizedJson, {
    List<String> fallbackJsons = const [],
    String? englishJson,
  }) {
    final messages = <String, String>{};
    final patterns = <NautermLocalizationPattern>[];
    final seenPatterns = <String>{};
    for (final json in [localizedJson, ...fallbackJsons]) {
      final decoded = jsonDecode(json) as Map<String, dynamic>;
      for (final entry in decoded.entries) {
        if (entry.key != '_patterns' && entry.value is String) {
          messages.putIfAbsent(entry.key, () => entry.value as String);
        }
      }
      for (final value in decoded['_patterns'] as List<dynamic>? ?? const []) {
        if (value case {
          'pattern': final String pattern,
          'replacement': final String replacement,
        }) {
          if (seenPatterns.add(pattern)) {
            patterns.add(
              NautermLocalizationPattern(RegExp(pattern), replacement),
            );
          }
        }
      }
    }
    final englishDecoded =
        jsonDecode(englishJson ?? localizedJson) as Map<String, dynamic>;
    final keysByEnglishFallback = <String, String>{};
    for (final entry in englishDecoded.entries) {
      if (entry.key != '_patterns' && entry.value is String) {
        keysByEnglishFallback.putIfAbsent(
          entry.value as String,
          () => entry.key,
        );
      }
    }
    final localizations = NautermLocalizations(
      locale,
      messages: Map.unmodifiable(messages),
      patterns: List.unmodifiable(patterns),
      keysByEnglishFallback: Map.unmodifiable(keysByEnglishFallback),
    );
    _loaded[_cacheKey(locale)] = localizations;
    return localizations;
  }
}

final _localizationArgument = RegExp(r'\{([^{}]+)\}');

String _interpolateLocalizationArgs(
  String message,
  Map<String, Object?> args, {
  bool includeAppName = false,
}) {
  if (args.isEmpty && (!includeAppName || !message.contains('{appName}'))) {
    return message;
  }
  return message.replaceAllMapped(_localizationArgument, (match) {
    final name = match[1]!;
    if (args.containsKey(name)) return args[name]?.toString() ?? '';
    if (includeAppName && name == 'appName') return nautermApplicationName;
    return match[0]!;
  });
}

String tr(
  String key, {
  String? fallback,
  Map<String, Object?> args = const {},
}) {
  if (appLanguage == AppLanguage.english &&
      NautermLocalizations.current.locale.languageCode != 'en') {
    return _interpolateLocalizationArgs(
      fallback ?? key,
      args,
      includeAppName: fallback != null,
    );
  }
  return NautermLocalizations.current.tr(key, fallback: fallback, args: args);
}

extension NautermLocalizationsContext on BuildContext {
  NautermLocalizations get l10n => NautermLocalizations.of(this);

  String tr(
    String key, {
    String? fallback,
    Map<String, Object?> args = const {},
  }) => l10n.tr(key, fallback: fallback, args: args);
}

class _NautermLocalizationsDelegate
    extends LocalizationsDelegate<NautermLocalizations> {
  const _NautermLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      locale.languageCode == 'en' || locale.languageCode == 'zh';

  @override
  Future<NautermLocalizations> load(Locale locale) {
    final cached = NautermLocalizations.cached(locale);
    if (cached != null) {
      NautermLocalizations.current = cached;
      return SynchronousFuture(cached);
    }
    return NautermLocalizations.load(locale).then((localizations) {
      NautermLocalizations.current = localizations;
      return localizations;
    });
  }

  @override
  bool shouldReload(_NautermLocalizationsDelegate old) => false;
}
