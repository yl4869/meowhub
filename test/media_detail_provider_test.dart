import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowhub/domain/entities/media_item.dart';
import 'package:meowhub/domain/entities/playback_plan.dart';
import 'package:meowhub/domain/entities/watch_history_item.dart';
import 'package:meowhub/domain/repositories/i_media_repository.dart';
import 'package:meowhub/domain/repositories/playback_repository.dart';
import 'package:meowhub/providers/media_detail_provider.dart';
import 'package:meowhub/providers/user_data_provider.dart';
import 'package:mocktail/mocktail.dart';

class MockUserDataProvider extends Mock implements UserDataProvider {}

class MockPlaybackRepository extends Mock implements PlaybackRepository {}

class MockMediaRepository extends Mock implements IMediaRepository {}

MediaItem episode(int index, {String? seriesId = 's-1'}) => MediaItem(
  id: index,
  title: 'Episode $index',
  originalTitle: 'Episode $index',
  type: MediaType.series,
  sourceType: WatchSourceType.emby,
  sourceId: 'ep-$index',
  indexNumber: index,
  seriesId: seriesId,
);

MediaItem seriesWithEpisodes(List<MediaItem> episodes) => const MediaItem(
  id: 100,
  title: 'Dark',
  originalTitle: 'Dark',
  type: MediaType.series,
  sourceType: WatchSourceType.emby,
  sourceId: 's-1',
).copyWith(playableItems: episodes);

const plan = PlaybackPlan(url: 'https://demo.local/stream', mediaSourceId: 'src-1');

void main() {
  late MockUserDataProvider userData;
  late MockPlaybackRepository playback;
  late MockMediaRepository media;
  late MediaDetailProvider provider;

  setUpAll(() {
    registerFallbackValue(episode(1));
    registerFallbackValue(const MediaPlaybackProgress(
      position: Duration.zero,
      duration: Duration.zero,
    ));
  });

  setUp(() {
    userData = MockUserDataProvider();
    playback = MockPlaybackRepository();
    media = MockMediaRepository();
    when(() => userData.playbackProgressForItem(any())).thenReturn(null);
    when(
      () => playback.getPlaybackPlan(
        any(),
        maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
        requireAvc: any(named: 'requireAvc'),
        audioStreamIndex: any(named: 'audioStreamIndex'),
        subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
        playSessionId: any(named: 'playSessionId'),
        preferTranscoding: any(named: 'preferTranscoding'),
      ),
    ).thenAnswer((_) async => plan);
    provider = MediaDetailProvider(
      userDataProvider: userData,
      playbackRepository: playback,
      mediaRepository: media,
    );
    addTearDown(provider.dispose);
  });

  group('loadEpisodes', () {
    test('加载剧集并选中首集，异步拉取播放计划', () async {
      final episodes = [episode(1), episode(2), episode(3)];

      await provider.loadEpisodes(seriesWithEpisodes(episodes));
      await pumpEventQueue();

      expect(provider.episodes, hasLength(3));
      expect(provider.loadedSeriesKey, 'emby:s-1');
      expect(provider.selectedIndex, 0);
      expect(provider.selectedEpisode!.sourceId, 'ep-1');
      expect(provider.isLoading, isFalse);
      expect(provider.selectedPlaybackPlan, plan);
    });

    test('无可播放子项时以自身为单集', () async {
      final series = const MediaItem(
        id: 100,
        title: 'Movie',
        originalTitle: 'Movie',
        type: MediaType.series,
        sourceType: WatchSourceType.emby,
        sourceId: 's-2',
      );

      await provider.loadEpisodes(series);
      await pumpEventQueue();

      expect(provider.episodes, hasLength(1));
      expect(provider.episodes.single.sourceId, 's-2');
    });

    test('initialSelectedIndex 越界自动 clamp', () async {
      final episodes = [episode(1), episode(2)];

      await provider.loadEpisodes(
        seriesWithEpisodes(episodes),
        initialSelectedIndex: 99,
      );
      await pumpEventQueue();

      expect(provider.selectedIndex, 1);
    });

    test('按最后播放集选中', () async {
      final episodes = [episode(1), episode(2), episode(3)];
      when(
        () => userData.playbackProgressForItem(episodes[1]),
      ).thenReturn(const MediaPlaybackProgress(
        position: Duration(minutes: 10),
        duration: Duration(minutes: 45),
      ));

      await provider.loadEpisodes(seriesWithEpisodes(episodes));
      await pumpEventQueue();

      expect(provider.selectedIndex, 1);
    });
  });

  group('播放计划缓存', () {
    test('二次进入同一集命中缓存，不再请求仓库', () async {
      final episodes = [episode(1), episode(2)];

      await provider.loadEpisodes(seriesWithEpisodes(episodes));
      await pumpEventQueue();
      provider.selectEpisode(1);
      await pumpEventQueue();
      provider.selectEpisode(0);
      await pumpEventQueue();
      provider.selectEpisode(1);
      await pumpEventQueue();

      verify(
        () => playback.getPlaybackPlan(
          any(),
          maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
          requireAvc: any(named: 'requireAvc'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          playSessionId: any(named: 'playSessionId'),
          preferTranscoding: any(named: 'preferTranscoding'),
        ),
      ).called(2); // 每集只请求一次
      expect(provider.playbackPlanForItem(episodes[1]), plan);
    });

    test('播放计划失败时静默降级，不残留 loading', () async {
      when(
        () => playback.getPlaybackPlan(
          any(),
          maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
          requireAvc: any(named: 'requireAvc'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          playSessionId: any(named: 'playSessionId'),
          preferTranscoding: any(named: 'preferTranscoding'),
        ),
      ).thenThrow(StateError('offline'));

      await provider.loadEpisodes(seriesWithEpisodes([episode(1)]));
      await pumpEventQueue();

      expect(provider.selectedPlaybackPlan, isNull);
      expect(provider.isLoadingPlaybackConfig, isFalse);
    });
  });

  group('selectEpisode 竞态保护', () {
    test('迟到的旧集响应不覆盖新集选择', () async {
      final episodes = [episode(1), episode(2)];
      final gate1 = Completer<PlaybackPlan>();
      var call = 0;
      when(
        () => playback.getPlaybackPlan(
          any(),
          maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
          requireAvc: any(named: 'requireAvc'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          playSessionId: any(named: 'playSessionId'),
          preferTranscoding: any(named: 'preferTranscoding'),
        ),
      ).thenAnswer((_) {
        call++;
        if (call == 1) return gate1.future;
        return Future.value(plan);
      });

      await provider.loadEpisodes(seriesWithEpisodes(episodes));
      // 首集请求挂起中，切到第二集
      provider.selectEpisode(1);
      await pumpEventQueue();
      // 第二集已就绪
      expect(provider.selectedPlaybackItemKey, 'emby:ep-2');
      expect(provider.selectedPlaybackPlan, plan);

      // 旧集响应迟到，应被丢弃
      gate1.complete(const PlaybackPlan(url: 'stale'));
      await pumpEventQueue();

      expect(provider.selectedPlaybackItemKey, 'emby:ep-2');
      expect(provider.selectedPlaybackPlan, plan);
    });
  });

  group('轨道查询辅助', () {
    test('selectedAudioStreamByIndex / selectedSubtitleStreamByIndex', () async {
      final item = episode(1);
      when(
        () => playback.getPlaybackPlan(
          any(),
          maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
          requireAvc: any(named: 'requireAvc'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          playSessionId: any(named: 'playSessionId'),
          preferTranscoding: any(named: 'preferTranscoding'),
        ),
      ).thenAnswer((_) async => const PlaybackPlan(
        url: 'u',
        audioStreams: [
          PlaybackStream(index: 1, title: 'EN'),
          PlaybackStream(index: 2, title: 'JA'),
        ],
        subtitleStreams: [
          PlaybackStream(index: 3, title: '中文'),
        ],
      ));

      await provider.loadEpisodes(seriesWithEpisodes([item]));
      await pumpEventQueue();

      expect(provider.selectedAudioStreamByIndex(2)!.title, 'JA');
      expect(provider.selectedAudioStreamByIndex(null), isNull);
      expect(provider.selectedSubtitleStreamByIndex(3)!.title, '中文');
      expect(provider.selectedSubtitleStreamByIndex(-1), isNull);
      expect(provider.selectedSubtitleStreamByIndex(9), isNull);
      expect(provider.selectedMediaSourceId, isNull); // 该计划未带 mediaSourceId
    });

    test('selectEpisode 越界 clamp，空列表安全', () {
      provider.selectEpisode(5); // 空列表，无操作
      expect(provider.selectedEpisode, isNull);
      expect(provider.selectedIndex, 0);
    });
  });

  group('updateDependencies', () {
    test('仓库切换清空播放计划缓存', () async {
      final episodes = [episode(1)];
      await provider.loadEpisodes(seriesWithEpisodes(episodes));
      await pumpEventQueue();
      expect(provider.playbackPlanForItem(episodes[0]), plan);

      final playback2 = MockPlaybackRepository();
      provider.updateDependencies(
        userDataProvider: userData,
        playbackRepository: playback2,
        mediaRepository: media,
      );

      expect(provider.playbackPlanForItem(episodes[0]), isNull);
      expect(provider.selectedPlaybackPlan, isNull);
    });

    test('相同依赖重复更新不重置状态', () async {
      final episodes = [episode(1)];
      await provider.loadEpisodes(seriesWithEpisodes(episodes));
      await pumpEventQueue();

      provider.updateDependencies(
        userDataProvider: userData,
        playbackRepository: playback,
        mediaRepository: media,
      );

      expect(provider.playbackPlanForItem(episodes[0]), plan);
    });
  });
}
