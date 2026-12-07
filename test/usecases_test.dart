import 'package:flutter_test/flutter_test.dart';
import 'package:meowhub/domain/entities/media_item.dart';
import 'package:meowhub/domain/entities/playback_plan.dart';
import 'package:meowhub/domain/entities/watch_history_item.dart';
import 'package:meowhub/domain/repositories/playback_repository.dart';
import 'package:meowhub/domain/repositories/watch_history_repository.dart';
import 'package:meowhub/domain/usecases/get_playback_plan.dart';
import 'package:meowhub/domain/usecases/get_unified_history.dart';
import 'package:meowhub/domain/usecases/update_watch_progress.dart';
import 'package:mocktail/mocktail.dart';

class MockWatchHistoryRepository extends Mock implements WatchHistoryRepository {}

class MockPlaybackRepository extends Mock implements PlaybackRepository {}

WatchHistoryItem buildHistoryItem({String id = 'h-1'}) => WatchHistoryItem(
  id: id,
  title: 'Inception',
  poster: '',
  position: const Duration(minutes: 30),
  duration: const Duration(minutes: 120),
  updatedAt: DateTime(2026, 7, 1),
  sourceType: WatchSourceType.emby,
);

MediaItem buildMediaItem() => const MediaItem(
  id: 1,
  title: 'Inception',
  originalTitle: 'Inception',
  type: MediaType.movie,
  sourceType: WatchSourceType.emby,
  sourceId: 'item-1',
);

void main() {
  group('GetUnifiedHistoryUseCase', () {
    test('委托仓库返回统一对账后的历史', () async {
      final repository = MockWatchHistoryRepository();
      final items = [buildHistoryItem(id: 'h-1'), buildHistoryItem(id: 'h-2')];
      when(() => repository.getUnifiedHistory())
          .thenAnswer((_) async => items);

      final result = await GetUnifiedHistoryUseCase(repository)();

      expect(result, same(items));
      verify(() => repository.getUnifiedHistory()).called(1);
    });

    test('仓库异常原样透传', () async {
      final repository = MockWatchHistoryRepository();
      when(() => repository.getUnifiedHistory())
          .thenThrow(StateError('merge failed'));

      expect(
        () => GetUnifiedHistoryUseCase(repository)(),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('UpdateWatchProgressUseCase', () {
    test('调用仓库 updateProgress 并透传条目', () async {
      final repository = MockWatchHistoryRepository();
      final item = buildHistoryItem();
      when(() => repository.updateProgress(item)).thenAnswer((_) async {});

      await UpdateWatchProgressUseCase(repository)(item);

      verify(() => repository.updateProgress(item)).called(1);
    });

    test('仓库异常原样透传', () async {
      final repository = MockWatchHistoryRepository();
      final item = buildHistoryItem();
      when(() => repository.updateProgress(item))
          .thenThrow(StateError('write failed'));

      expect(
        () => UpdateWatchProgressUseCase(repository)(item),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('GetPlaybackPlanUseCase', () {
    test('全部参数透传给仓库', () async {
      final repository = MockPlaybackRepository();
      final item = buildMediaItem();
      const plan = PlaybackPlan(url: 'https://demo.local/stream');
      when(
        () => repository.getPlaybackPlan(
          item,
          maxStreamingBitrate: 5000000,
          requireAvc: true,
          audioStreamIndex: 2,
          subtitleStreamIndex: 3,
          playSessionId: 'ps-1',
          preferTranscoding: true,
        ),
      ).thenAnswer((_) async => plan);

      final result = await GetPlaybackPlanUseCase(repository)(
        item,
        maxStreamingBitrate: 5000000,
        requireAvc: true,
        audioStreamIndex: 2,
        subtitleStreamIndex: 3,
        playSessionId: 'ps-1',
        preferTranscoding: true,
      );

      expect(result, same(plan));
      verify(
        () => repository.getPlaybackPlan(
          item,
          maxStreamingBitrate: 5000000,
          requireAvc: true,
          audioStreamIndex: 2,
          subtitleStreamIndex: 3,
          playSessionId: 'ps-1',
          preferTranscoding: true,
        ),
      ).called(1);
    });

    test('默认参数：preferTranscoding=false、其余为 null', () async {
      final repository = MockPlaybackRepository();
      final item = buildMediaItem();
      const plan = PlaybackPlan(url: 'https://demo.local/stream');
      Map<Symbol, dynamic>? recorded;
      when(
        () => repository.getPlaybackPlan(
          item,
          maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
          requireAvc: any(named: 'requireAvc'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          playSessionId: any(named: 'playSessionId'),
          preferTranscoding: any(named: 'preferTranscoding'),
        ),
      ).thenAnswer((invocation) async {
        recorded = invocation.namedArguments;
        return plan;
      });

      await GetPlaybackPlanUseCase(repository)(item);

      expect(recorded, isNotNull);
      expect(recorded![#maxStreamingBitrate], isNull);
      expect(recorded![#requireAvc], isNull);
      expect(recorded![#audioStreamIndex], isNull);
      expect(recorded![#subtitleStreamIndex], isNull);
      expect(recorded![#playSessionId], isNull);
      expect(recorded![#preferTranscoding], isFalse);
    });
  });
}
