import 'dart:convert';

import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Kanchipuram.clearSession();
    Kanchipuram.resetLegacyPrefsWipeForTesting();
    Kanchipuram.retryDelayOverride = (_) => Duration.zero;
  });

  tearDown(() {
    Kanchipuram.clearSession();
    Kanchipuram.resetLegacyPrefsWipeForTesting();
    Kanchipuram.retryDelayOverride = null;
  });

  group('Fix 2 — MovieBox sign-in removed & legacy prefs wipe', () {
    test('wipeLegacySignInPrefs deletes all 5 sign-in keys and keeps unrelated prefs',
        () async {
      SharedPreferences.setMockInitialValues({
        'kanchipuram_user_cookie': 'stale-cookie',
        'kanchipuram_user_token': 'stale-token',
        'kanchipuram_verified_auth_token': 'stale-verified',
        'kanchipuram_user_max_resolution': 1080,
        'kanchipuram_user_is_vip': true,
        'downloads_folder': '/storage/downloads',
        'watchlist_ids': '1,2,3',
        'theme_mode': 'dark',
      });

      await Kanchipuram.wipeLegacySignInPrefs();
      // Idempotent second call must be a safe no-op.
      await Kanchipuram.wipeLegacySignInPrefs();

      final prefs = await SharedPreferences.getInstance();
      for (final key in Kanchipuram.legacySignInPrefKeys) {
        expect(prefs.containsKey(key), isFalse, reason: 'Expected wiped: $key');
      }
      expect(prefs.getString('downloads_folder'), '/storage/downloads');
      expect(prefs.getString('watchlist_ids'), '1,2,3');
      expect(prefs.getString('theme_mode'), 'dark');
    });

    test('Kanchipuram guest detail request always uses pure guest JWT even with stale prefs',
        () async {
      SharedPreferences.setMockInitialValues({
        'kanchipuram_verified_auth_token': 'orphaned-user-token',
      });
      await Kanchipuram.wipeLegacySignInPrefs();

      final authHeadersSeen = <String?>[];
      final client = MockClient((req) async {
        if (req.url.path == '/wefeed-h5api-bff/home') {
          return http.Response(
            '{}',
            200,
            headers: {'x-user': jsonEncode({'token': 'guest-jwt-only'})},
          );
        }
        if (req.url.path == '/wefeed-h5api-bff/detail') {
          authHeadersSeen.add(req.headers['Authorization']);
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'subject': {'title': 'Manjummel Boys', 'dubs': []},
              },
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final detail = await Kanchipuram.fetchDetailPublic(
        detailPath: 'manjummel-boys-ml',
        hostsOverride: ['https://h5-api.aoneroom.com'],
        client: client,
      );
      expect(detail, isNotNull);
      expect(authHeadersSeen, ['Bearer guest-jwt-only']);
    });
  });
}
