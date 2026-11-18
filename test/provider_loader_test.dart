import 'dart:async';

import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flixquest/video_providers/provider_loader.dart';
import 'package:flutter_test/flutter_test.dart';

ProviderLoadResult _links() => ProviderLoadResult(
      success: true,
      videoLinks: [RegularVideoLinks(url: 'https://example.com/video.m3u8')],
    );

const _failed = ProviderLoadResult(errorMessage: 'No sources');

void main() {
  test('first success wins even when an earlier provider is still loading',
      () async {
    final slowResult = Completer<ProviderLoadResult>();
    final fastResult = Completer<ProviderLoadResult>();
    final providers = [
      VideoProvider.scraper(id: 'slow', name: 'Slow'),
      VideoProvider.scraper(id: 'fast', name: 'Fast'),
    ];
    final completedProviders = <String>[];

    final selectionFuture = ProviderLoader.loadFirstSuccessful(
      providers: providers,
      load: (provider) =>
          provider.apiId == 'slow' ? slowResult.future : fastResult.future,
      onResult: (_, provider, __) => completedProviders.add(provider.apiId!),
    );

    fastResult.complete(_links());
    // The fast second provider is selected at once: the race no longer
    // waits for the slow first provider to resolve.
    final selection =
        await selectionFuture.timeout(const Duration(seconds: 2));

    expect(selection?.provider.apiId, 'fast');
    expect(
      selection?.batchResults.keys,
      unorderedEquals(['scraper:slow', 'scraper:fast']),
    );
    expect(completedProviders, ['fast']);
    slowResult.complete(_failed);
  });

  test('a settled provider starts the next one without waiting for the rest',
      () async {
    final results = List.generate(5, (_) => Completer<ProviderLoadResult>());
    final providers = List.generate(
      5,
      (index) => VideoProvider.scraper(id: '$index', name: 'Provider $index'),
    );
    final startedProviders = <String>[];

    final selectionFuture = ProviderLoader.loadFirstSuccessful(
      providers: providers,
      load: (provider) {
        startedProviders.add(provider.apiId!);
        return results[int.parse(provider.apiId!)].future;
      },
    );
    await Future<void>.delayed(Duration.zero);
    expect(startedProviders, ['0', '1', '2']);

    // One slow failure no longer gates the rest: provider 3 starts as
    // soon as provider 0 settles, while 1 and 2 are still loading.
    results[0].complete(_failed);
    await Future<void>.delayed(Duration.zero);
    expect(startedProviders, ['0', '1', '2', '3']);

    results[1].complete(_failed);
    await Future<void>.delayed(Duration.zero);
    expect(startedProviders, ['0', '1', '2', '3', '4']);

    results[3].complete(_links());
    expect((await selectionFuture)?.provider.apiId, '3');
    results[2].complete(_failed);
    results[4].complete(_failed);
  });

  test('a slow provider that never settles does not gate a later success',
      () async {
    final results = List.generate(4, (_) => Completer<ProviderLoadResult>());
    final providers = List.generate(
      4,
      (index) => VideoProvider.scraper(id: '$index', name: 'Provider $index'),
    );
    final startedProviders = <String>[];

    final selectionFuture = ProviderLoader.loadFirstSuccessful(
      providers: providers,
      load: (provider) {
        startedProviders.add(provider.apiId!);
        return results[int.parse(provider.apiId!)].future;
      },
    );
    await Future<void>.delayed(Duration.zero);
    expect(startedProviders, ['0', '1', '2']);

    // Provider 0 never answers. Provider 1 failing is enough for
    // provider 3 to start: the race no longer waits for the whole
    // window before asking the next provider in order.
    results[1].complete(_failed);
    await Future<void>.delayed(Duration.zero);
    expect(startedProviders, ['0', '1', '2', '3']);

    results[3].complete(_links());
    final selection =
        await selectionFuture.timeout(const Duration(seconds: 2));
    expect(selection?.provider.apiId, '3');
    results[0].complete(_failed);
    results[2].complete(_failed);
  });

  test('sticky provider wins when it answers inside the window', () async {
    final stickyResult = Completer<ProviderLoadResult>();
    final fastResult = Completer<ProviderLoadResult>();
    final providers = [
      VideoProvider.scraper(id: 'sticky', name: 'Sticky'),
      VideoProvider.scraper(id: 'fast', name: 'Fast'),
    ];

    final selectionFuture = ProviderLoader.loadFirstSuccessful(
      providers: providers,
      load: (provider) => provider.apiId == 'sticky'
          ? stickyResult.future
          : fastResult.future,
      preferredIndex: 0,
      preferredWait: const Duration(milliseconds: 150),
    );

    fastResult.complete(_links());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    stickyResult.complete(_links());

    expect((await selectionFuture)?.provider.apiId, 'sticky');
  });

  test('a slow sticky provider loses to a fast alternative after the window',
      () async {
    final stickyResult = Completer<ProviderLoadResult>();
    final fastResult = Completer<ProviderLoadResult>();
    final providers = [
      VideoProvider.scraper(id: 'sticky', name: 'Sticky'),
      VideoProvider.scraper(id: 'fast', name: 'Fast'),
    ];

    final selectionFuture = ProviderLoader.loadFirstSuccessful(
      providers: providers,
      load: (provider) => provider.apiId == 'sticky'
          ? stickyResult.future
          : fastResult.future,
      preferredIndex: 0,
      preferredWait: const Duration(milliseconds: 100),
    );

    fastResult.complete(_links());
    // The window passes with the sticky provider still silent, so the
    // fast answer plays instead of waiting any longer.
    final selection =
        await selectionFuture.timeout(const Duration(seconds: 2));
    expect(selection?.provider.apiId, 'fast');
    stickyResult.complete(_links());
  });

  test('a failed sticky provider does not hold back a fast alternative',
      () async {
    final stickyResult = Completer<ProviderLoadResult>();
    final fastResult = Completer<ProviderLoadResult>();
    final providers = [
      VideoProvider.scraper(id: 'sticky', name: 'Sticky'),
      VideoProvider.scraper(id: 'fast', name: 'Fast'),
    ];

    final selectionFuture = ProviderLoader.loadFirstSuccessful(
      providers: providers,
      load: (provider) => provider.apiId == 'sticky'
          ? stickyResult.future
          : fastResult.future,
      preferredIndex: 0,
      // Far longer than the test runs: a failure must cut the wait short.
      preferredWait: const Duration(seconds: 30),
    );

    stickyResult.complete(_failed);
    fastResult.complete(_links());
    final selection =
        await selectionFuture.timeout(const Duration(seconds: 2));
    expect(selection?.provider.apiId, 'fast');
  });

  test('a preferred provider outside the batch in flight holds nothing back',
      () async {
    final results = List.generate(4, (_) => Completer<ProviderLoadResult>());
    final providers = List.generate(
      4,
      (index) => VideoProvider.scraper(id: '$index', name: 'Provider $index'),
    );

    final selectionFuture = ProviderLoader.loadFirstSuccessful(
      providers: providers,
      load: (provider) => results[int.parse(provider.apiId!)].future,
      preferredIndex: 3,
      preferredWait: const Duration(seconds: 30),
    );

    results[0].complete(_links());
    final selection =
        await selectionFuture.timeout(const Duration(seconds: 2));
    expect(selection?.provider.apiId, '0');
    for (var index = 1; index < 4; index++) {
      results[index].complete(_failed);
    }
  });

  test('returns null when every provider in every batch fails', () async {
    final providers = List.generate(
      4,
      (index) => VideoProvider.scraper(id: '$index', name: 'Provider $index'),
    );

    final selection = await ProviderLoader.loadFirstSuccessful(
      providers: providers,
      load: (_) async => _failed,
    );
    expect(selection, isNull);
  });
}
