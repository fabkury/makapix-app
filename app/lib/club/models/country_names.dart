import 'country_names.g.dart';

final Map<String, Map<String, String>> _byLanguage = {};

/// The name of an ISO 3166-1 alpha-2 country in the app language [language] ("pt"), or the code
/// itself when it is not one CLDR knows.
String countryName(String code, String language) {
  final lang = kCountryNames.containsKey(language) ? language : 'en';
  final names = _byLanguage.putIfAbsent(lang, () {
    final list = kCountryNames[lang]!.split('|');
    return {
      for (var i = 0; i < list.length; i++) kCountryCodes.substring(2 * i, 2 * i + 2): list[i],
    };
  });
  return names[code.toUpperCase()] ?? code;
}

/// The flag emoji of a two-letter country code (two regional-indicator letters), or an empty
/// string for anything else. Windows has no flag glyphs and shows the two letters instead.
String countryFlag(String code) {
  final c = code.toUpperCase();
  if (!RegExp(r'^[A-Z]{2}$').hasMatch(c)) return '';
  return String.fromCharCodes([for (final u in c.codeUnits) 0x1F1E6 + u - 0x41]);
}
