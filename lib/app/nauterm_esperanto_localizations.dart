import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoLocalizations, DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show DefaultMaterialLocalizations, MaterialLocalizations, TimeOfDay;

// Flutter does not ship Esperanto labels for its editing controls.
const nautermEsperantoDelegates = <LocalizationsDelegate<dynamic>>[
  _EsperantoDelegate<MaterialLocalizations>(_EsperantoMaterialLocalizations()),
  _EsperantoDelegate<CupertinoLocalizations>(
    _EsperantoCupertinoLocalizations(),
  ),
];

class _EsperantoDelegate<T> extends LocalizationsDelegate<T> {
  const _EsperantoDelegate(this.localizations);

  final T localizations;

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'eo';

  @override
  Future<T> load(Locale locale) => SynchronousFuture(localizations);

  @override
  bool shouldReload(_EsperantoDelegate<T> old) => false;
}

class _EsperantoMaterialLocalizations extends DefaultMaterialLocalizations {
  const _EsperantoMaterialLocalizations();

  @override
  String get backButtonTooltip => 'Reen';
  @override
  String get closeButtonTooltip => 'Fermi';
  @override
  String get cancelButtonLabel => 'Nuligi';
  @override
  String get closeButtonLabel => 'Fermi';
  @override
  String get copyButtonLabel => 'Kopii';
  @override
  String get cutButtonLabel => 'Eltondi';
  @override
  String get pasteButtonLabel => 'Alglui';
  @override
  String get selectAllButtonLabel => 'Elekti ĉion';
  @override
  String get lookUpButtonLabel => 'Serĉi en vortaro';
  @override
  String get searchWebButtonLabel => 'Serĉi en la reto';
  @override
  String get shareButtonLabel => 'Kunhavigi';
  @override
  String get modalBarrierDismissLabel => 'Fermi';

  @override
  String formatShortDate(DateTime date) =>
      "${date.year}-${date.month.toString().padLeft(2, '0')}-"
      "${date.day.toString().padLeft(2, '0')}";

  @override
  String formatTimeOfDay(
    TimeOfDay time, {
    bool alwaysUse24HourFormat = false,
  }) => super.formatTimeOfDay(time, alwaysUse24HourFormat: true);
}

class _EsperantoCupertinoLocalizations extends DefaultCupertinoLocalizations {
  const _EsperantoCupertinoLocalizations();

  @override
  String get copyButtonLabel => 'Kopii';
  @override
  String get cutButtonLabel => 'Eltondi';
  @override
  String get pasteButtonLabel => 'Alglui';
  @override
  String get selectAllButtonLabel => 'Elekti ĉion';
  @override
  String get lookUpButtonLabel => 'Serĉi en vortaro';
  @override
  String get searchWebButtonLabel => 'Serĉi en la reto';
  @override
  String get shareButtonLabel => 'Kunhavigi…';
  @override
  String get cancelButtonLabel => 'Nuligi';
  @override
  String get searchTextFieldPlaceholderLabel => 'Serĉi';
  @override
  String get modalBarrierDismissLabel => 'Fermi';
  @override
  String get menuDismissLabel => 'Fermi la menuon';
}
