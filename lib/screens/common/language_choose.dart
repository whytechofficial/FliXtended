import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../../models/app_languages.dart';
import '../../widgets/liquid_glass.dart';
import '/provider/settings_provider.dart';

/// The languages the app itself is translated into, named in the current
/// language.
List<AppLanguages> appLanguageChoices() => <AppLanguages>[
      AppLanguages(
        flag: '🇬🇧',
        languageName: tr('english'),
        languageCode: 'en',
      ),
      AppLanguages(
        flag: '🇦🇪',
        languageName: tr('arabic'),
        languageCode: 'ar',
      ),
      AppLanguages(
        flag: '🇪🇸',
        languageName: tr('spanish'),
        languageCode: 'es',
      ),
      AppLanguages(
        flag: '🇮🇳',
        languageName: tr('hindi'),
        languageCode: 'hi',
      ),
      AppLanguages(
        flag: '🇮🇹',
        languageName: tr('italian'),
        languageCode: 'it',
      ),
      AppLanguages(
        flag: '🇫🇷',
        languageName: tr('french'),
        languageCode: 'fr',
      ),
    ];

class AppLanguageChoose extends StatelessWidget {
  const AppLanguageChoose({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Scaffold(
      backgroundColor: palette.page,
      body: SafeArea(
        top: true,
        bottom: false,
        // Beta110 item 5: the header floats over the scrolling language
        // list, transparent like Home's — the back circle and the
        // "Choose language" title pill float, and the list runs under
        // them. The list's top padding clears the floating block
        // (8 + 48 + 8).
        child: Stack(
          children: <Widget>[
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    gutter,
                    AppSpace.sm + 48.0 + AppSpace.sm,
                    gutter,
                    AppSpace.xxxl + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: <Widget>[
                    SettingsGroup(
                      title: tr('app_language'),
                      children: <Widget>[
                        for (final language in appLanguageChoices())
                          SelectableRow(
                            label: language.languageName,
                            leading: LanguageFlag(language.flag),
                            selected: settings.appLanguage ==
                                language.languageCode,
                            onTap: () {
                              settings.appLanguage = language.languageCode;
                              EasyLocalization.of(context)!
                                  .setLocale(Locale(language.languageCode));
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: AppSpace.sm,
              left: gutter,
              right: gutter,
              child: GlassHeaderRow(
                glass: true,
                title: tr('choose_language'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
