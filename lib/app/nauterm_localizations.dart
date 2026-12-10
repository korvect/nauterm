import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;

import 'nauterm_esperanto_localizations.dart';

const nautermApplicationName = 'Nauterm';

enum AppLanguage {
  system,
  english,
  simplifiedChinese,
  traditionalChinese,
  traditionalChineseTW,
  traditionalChineseHK,
  traditionalChineseMO,
  spanish,
  spanishSpain,
  latinAmericanSpanish,
  esperanto;

  static AppLanguage fromString(String? value) {
    return switch (value) {
      'en' => AppLanguage.english,
      'zh-CN' || 'zh' => AppLanguage.simplifiedChinese,
      'zh-Hant' => AppLanguage.traditionalChinese,
      'zh-Hant-TW' => AppLanguage.traditionalChineseTW,
      'zh-Hant-HK' => AppLanguage.traditionalChineseHK,
      'zh-Hant-MO' => AppLanguage.traditionalChineseMO,
      'es' => AppLanguage.spanish,
      'es-ES' => AppLanguage.spanishSpain,
      'es-419' => AppLanguage.latinAmericanSpanish,
      'eo' => AppLanguage.esperanto,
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
    AppLanguage.spanish => 'es',
    AppLanguage.spanishSpain => 'es-ES',
    AppLanguage.latinAmericanSpanish => 'es-419',
    AppLanguage.esperanto => 'eo',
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
    AppLanguage.spanish => const Locale('es'),
    AppLanguage.spanishSpain => const Locale('es', 'ES'),
    AppLanguage.latinAmericanSpanish => const Locale('es', '419'),
    AppLanguage.esperanto => const Locale('eo'),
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
    AppLanguage.spanish => localizations.tr('language.spanish.autonym'),
    AppLanguage.spanishSpain => localizations.tr(
      'language.spanishSpain.autonym',
    ),
    AppLanguage.latinAmericanSpanish => localizations.tr(
      'language.latinAmericanSpanish.autonym',
    ),
    AppLanguage.esperanto => localizations.tr('language.esperanto.autonym'),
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
    Locale('es'),
    Locale('es', 'ES'),
    Locale('es', '419'),
    Locale('eo'),
  ];

  // The country locales that inherit from es-419 in CLDR.
  static const _latinAmericanSpanishRegions = <String>{
    '419',
    'AR',
    'BO',
    'BR',
    'BZ',
    'CL',
    'CO',
    'CR',
    'CU',
    'DO',
    'EC',
    'GT',
    'HN',
    'JP',
    'MX',
    'NI',
    'PA',
    'PE',
    'PR',
    'PY',
    'SV',
    'US',
    'UY',
    'VE',
  };

  static String? _spanishRegion(Locale locale) {
    final region = locale.countryCode?.toUpperCase();
    if (region == 'ES') return region;
    return _latinAmericanSpanishRegions.contains(region) ? '419' : null;
  }

  static Locale resolveLocales(
    List<Locale>? preferred,
    Iterable<Locale> supported,
  ) {
    return basicLocaleListResolution(
      preferred
          ?.map((locale) {
            if (locale.languageCode != 'es') return locale;
            return Locale('es', _spanishRegion(locale));
          })
          .toList(growable: false),
      supported,
    );
  }

  static const LocalizationsDelegate<NautermLocalizations> delegate =
      _NautermLocalizationsDelegate();
  static const delegates = <LocalizationsDelegate<dynamic>>[
    delegate,
    ...nautermEsperantoDelegates,
    ...GlobalMaterialLocalizations.delegates,
  ];
  static final Map<Locale, NautermLocalizations> _loaded = {};

  static const _englishAsset = 'assets/i18n/en.json';

  static List<String> _assetsFor(Locale locale) {
    if (locale.languageCode == 'es') {
      final region = _spanishRegion(locale);
      return [
        if (region != null) 'assets/i18n/es_$region.json',
        'assets/i18n/es.json',
        _englishAsset,
      ];
    }
    if (locale.languageCode == 'eo') {
      return const ['assets/i18n/eo.json', _englishAsset];
    }
    if (locale.languageCode != 'zh') return const [_englishAsset];
    final script = locale.scriptCode?.toLowerCase();
    final region = locale.countryCode?.toLowerCase();
    final isTraditional =
        script == 'hant' ||
        (script != 'hans' &&
            (region == 'tw' || region == 'hk' || region == 'mo'));
    if (!isTraditional) return const ['assets/i18n/zh_CN.json', _englishAsset];
    final regionalAsset = switch (region) {
      'tw' => 'assets/i18n/zh_Hant_TW.json',
      'hk' || 'mo' => 'assets/i18n/zh_Hant_HK_MO.json',
      _ => null,
    };
    return [?regionalAsset, 'assets/i18n/zh_Hant.json', _englishAsset];
  }

  static NautermLocalizations? cached(Locale locale) => _loaded[locale];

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
    final loaded = await Future.wait(
      _assetsFor(locale).map(rootBundle.loadString),
    );
    if (loaded.length == 1) return parse(locale, loaded.single);
    return parse(
      locale,
      loaded.first,
      fallbackJsons: loaded.sublist(1, loaded.length - 1),
      englishJson: loaded.last,
    );
  }

  @visibleForTesting
  static NautermLocalizations parse(
    Locale locale,
    String localizedJson, {
    List<String> fallbackJsons = const [],
    String? englishJson,
  }) {
    final localized = jsonDecode(localizedJson) as Map<String, dynamic>;
    final english = englishJson == null
        ? localized
        : jsonDecode(englishJson) as Map<String, dynamic>;
    final messages = <String, String>{};
    final keysByEnglishFallback = <String, String>{};
    for (final entry in english.entries) {
      if (entry.value case final String message when entry.key != '_patterns') {
        messages[entry.key] = message;
        keysByEnglishFallback.putIfAbsent(message, () => entry.key);
      }
    }

    // Add rules in base order. Replacing a translation keeps its position.
    final patternTranslations = <String, String>{};
    for (final catalog in [
      ...fallbackJsons.reversed.map(
        (json) => jsonDecode(json) as Map<String, dynamic>,
      ),
      localized,
    ]) {
      for (final entry in catalog.entries) {
        if (entry.value case final String message
            when entry.key != '_patterns') {
          messages[entry.key] = message;
        }
      }
      for (final value in catalog['_patterns'] as List<dynamic>? ?? const []) {
        if (value case {
          'pattern': final String pattern,
          'replacement': final String replacement,
        }) {
          patternTranslations[pattern] = replacement;
        }
      }
    }
    final localizations = NautermLocalizations(
      locale,
      messages: Map.unmodifiable(messages),
      patterns: List.unmodifiable([
        for (final entry in patternTranslations.entries)
          NautermLocalizationPattern(RegExp(entry.key), entry.value),
      ]),
      keysByEnglishFallback: Map.unmodifiable(keysByEnglishFallback),
    );
    _loaded[locale] = localizations;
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
      const {'en', 'zh', 'es', 'eo'}.contains(locale.languageCode);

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
