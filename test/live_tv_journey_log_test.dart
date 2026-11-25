import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/services/live_tv_journey_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('liveTvAppVersion', () {
    late final String savedVersion;
    late final String savedBuild;

    setUpAll(() {
      savedVersion = currentAppVersion;
      savedBuild = currentAppBuildNumber;
    });

    tearDownAll(() {
      currentAppVersion = savedVersion;
      currentAppBuildNumber = savedBuild;
    });

    tearDown(() {
      currentAppVersion = '';
      currentAppBuildNumber = '';
    });

    test('unknown when nothing is resolved yet', () {
      expect(liveTvAppVersion(), 'unknown');
    });

    test('version alone when the build number is missing', () {
      currentAppVersion = '4.4.2-beta';
      expect(liveTvAppVersion(), '4.4.2-beta');
    });

    test('version and build number together', () {
      currentAppVersion = '4.4.2-beta';
      currentAppBuildNumber = '99';
      expect(liveTvAppVersion(), '4.4.2-beta+99');
    });
  });

  group('liveTvErrorSummary', () {
    test('short errors pass through unchanged', () {
      expect(
        liveTvErrorSummary(StateError('catalog empty')),
        'Bad state: catalog empty',
      );
    });

    test('long errors are truncated to one line', () {
      final summary = liveTvErrorSummary(StateError('x' * 500));
      expect(summary.length, lessThanOrEqualTo(201));
      expect(summary, endsWith('…'));
      expect(summary, isNot(contains('\n')));
    });

    test('newlines are flattened', () {
      expect(
        liveTvErrorSummary(StateError('line one\nline two')),
        'Bad state: line one line two',
      );
    });
  });
}
