import 'package:better_player_plus/better_player_plus.dart';
import 'package:flixquest/screens/common/player.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('audioTrackIsTicked', () {
    BetterPlayerAsmsAudioTrack track(String language, {bool isDefault = false}) =>
        BetterPlayerAsmsAudioTrack(
          language: language,
          isDefault: isDefault,
        );

    test('ticks the picked track, and only it', () {
      final tracks = <BetterPlayerAsmsAudioTrack>[
        track('eng', isDefault: true),
        track('hin'),
        track('tam'),
      ];
      final selected = tracks[2];

      expect(audioTrackIsTicked(tracks, selected, 0), isFalse);
      expect(audioTrackIsTicked(tracks, selected, 1), isFalse);
      expect(audioTrackIsTicked(tracks, selected, 2), isTrue);
    });

    test('with nothing picked, ticks the default track', () {
      final tracks = <BetterPlayerAsmsAudioTrack>[
        track('eng'),
        track('hin', isDefault: true),
        track('tam'),
      ];

      expect(audioTrackIsTicked(tracks, null, 0), isFalse);
      expect(audioTrackIsTicked(tracks, null, 1), isTrue);
      expect(audioTrackIsTicked(tracks, null, 2), isFalse);
    });

    test('with nothing picked and no default, ticks the first track', () {
      final tracks = <BetterPlayerAsmsAudioTrack>[
        track('eng'),
        track('hin'),
        track('tam'),
      ];

      expect(audioTrackIsTicked(tracks, null, 0), isTrue);
      expect(audioTrackIsTicked(tracks, null, 1), isFalse);
      expect(audioTrackIsTicked(tracks, null, 2), isFalse);
    });

    test('a stale pick that is no longer listed ticks nothing', () {
      final tracks = <BetterPlayerAsmsAudioTrack>[
        track('eng', isDefault: true),
        track('hin'),
      ];
      final selected = track('tam');

      expect(audioTrackIsTicked(tracks, selected, 0), isFalse);
      expect(audioTrackIsTicked(tracks, selected, 1), isFalse);
    });
  });
}
