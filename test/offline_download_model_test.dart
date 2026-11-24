import 'package:flixquest/models/offline_download.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<Object?, Object?> map({bool includeWaiting = true, bool waiting = true}) {
    return <Object?, Object?>{
      'id': 'movie-1',
      'title': 'Test Movie',
      'mediaType': 'video',
      'quality': 'Auto',
      'state': 'stopped',
      'progress': 42.0,
      'bytesDownloaded': 10,
      'contentLength': 100,
      'createdAt': 0,
      if (includeWaiting) 'waitingForNetwork': waiting,
    };
  }

  test('waitingForNetwork parses true', () {
    final download = OfflineDownload.fromMap(map());
    expect(download.waitingForNetwork, isTrue);
    expect(download.state, OfflineDownloadState.stopped);
  });

  test('waitingForNetwork parses false', () {
    final download = OfflineDownload.fromMap(map(waiting: false));
    expect(download.waitingForNetwork, isFalse);
  });

  test('waitingForNetwork defaults to false for older records', () {
    final download = OfflineDownload.fromMap(map(includeWaiting: false));
    expect(download.waitingForNetwork, isFalse);
  });
}
