import 'package:flutter_test/flutter_test.dart';
import 'package:meowhub/domain/entities/media_item.dart';
import 'package:meowhub/domain/entities/media_service_config.dart';
import 'package:meowhub/domain/entities/watch_history_item.dart';
import 'package:meowhub/domain/repositories/i_media_service_manager.dart';
import 'package:meowhub/domain/repositories/watch_history_repository.dart';
import 'package:meowhub/providers/user_data_provider.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockMediaServiceManager extends Mock implements IMediaServiceManager {}

class MockWatchHistoryRepository extends Mock implements WatchHistoryRepository {}

WatchHistoryItem historyItem({
  String id = '1',
  Duration position = Duration.zero,
  Duration duration = const Duration(minutes: 100),
  DateTime? updatedAt,
  String? seriesId,
  int? indexNumber,
  WatchSourceType sourceType = WatchSourceType.emby,
}) {
  return WatchHistoryItem(
    id: id,
    title: 'title-$id',
    poster: '',
    position: position,
    duration: duration,
    updatedAt: updatedAt ?? DateTime(2026, 7, 1),
    sourceType: sourceType,
    seriesId: seriesId,
    indexNumber: indexNumber,
  );
}

MediaItem mediaItem({
  String sourceId = '1',
  MediaType type = MediaType.movie,
  String? seriesId,
  int? indexNumber,
  MediaPlaybackProgress? progress,
}) {
  return MediaItem(
    id: 1,
    title: 'Inception',
    originalTitle: 'Inception',
    type: type,
    sourceType: WatchSourceType.emby,
    sourceId: sourceId,
    seriesId: seriesId,
    indexNumber: indexNumber,
    playbackProgress: progress,
    lastPlayedAt: DateTime(2026, 7, 2),
  );
}

void main() {
  late MockMediaServiceManager manager;
  late MockWatchHistoryRepository repository;
  late UserDataProvider provider;

  setUpAll(() {
    registerFallbackValue(WatchSourceType.emby);
    registerFallbackValue(historyItem());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    manager = MockMediaServiceManager();
    repository = MockWatchHistoryRepository();
    when(() => manager.getSavedConfig()).thenReturn(null);
    when(() => repository.getHistoryBySource(any()))
        .thenAnswer((_) async => const []);
    when(() => repository.updateProgress(any())).thenAnswer((_) async {});
    provider = UserDataProvider(
      mediaServiceManager: manager,
      watchHistoryRepository: repository,
    );
  });

  tearDown(() {
    provider.dispose();
  });

  group('收藏', () {
    test('toggleFavorite 添加与移除', () {
      final item = mediaItem();

      expect(provider.toggleFavorite(item), isTrue);
      expect(provider.isFavorite(item.id), isTrue);
      expect(provider.favoriteCount, 1);

      expect(provider.toggleFavorite(item), isFalse);
      expect(provider.isFavorite(item.id), isFalse);
      expect(provider.favoriteCount, 0);
    });
  });

  group('内存进度更新', () {
    test('updateProgressMemoryOnly 写入后可查询进度', () {
      provider.updateProgressMemoryOnly(
        historyItem(position: const Duration(minutes: 30)),
      );

      final progress = provider.playbackProgressFor(1);
      expect(progress, isNotNull);
      expect(progress!.position, const Duration(minutes: 30));
      expect(provider.progressFractionFor(1), closeTo(0.3, 0.001));
    });

    test('小幅回退被拒绝，位置取较大值', () {
      provider.updateProgressMemoryOnly(
        historyItem(position: const Duration(minutes: 10)),
      );
      provider.updateProgressMemoryOnly(
        historyItem(position: const Duration(minutes: 9, seconds: 50)),
      );

      expect(
        provider.playbackProgressFor(1)!.position,
        const Duration(minutes: 10),
      );
    });

    test('大幅回退默认拒绝（不显式允许时）', () {
      provider.updateProgressMemoryOnly(
        historyItem(position: const Duration(minutes: 10)),
      );
      provider.updateProgressMemoryOnly(
        historyItem(position: const Duration(minutes: 1)),
      );

      expect(
        provider.playbackProgressFor(1)!.position,
        const Duration(minutes: 10),
      );
    });

    test('显式允许且超过阈值的回退被接受（手动 seek 场景）', () {
      provider.updateProgressMemoryOnly(
        historyItem(position: const Duration(minutes: 10)),
      );
      provider.updateProgressMemoryOnly(
        historyItem(position: const Duration(minutes: 1)),
        allowPositionRegression: true,
      );

      expect(
        provider.playbackProgressFor(1)!.position,
        const Duration(minutes: 1),
      );
    });

    test('duration 取最大值，updatedAt 取较新', () {
      provider.updateProgressMemoryOnly(
        historyItem(
          duration: const Duration(minutes: 100),
          updatedAt: DateTime(2026, 7, 1),
        ),
      );
      provider.updateProgressMemoryOnly(
        historyItem(
          position: const Duration(minutes: 40),
          duration: const Duration(minutes: 90),
          updatedAt: DateTime(2026, 7, 3),
        ),
      );

      final item = provider.watchHistory.single;
      expect(item.duration, const Duration(minutes: 100));
      expect(item.updatedAt, DateTime(2026, 7, 3));
    });

    test('watchHistory 按 updatedAt 降序', () {
      provider.updateProgressMemoryOnly(
        historyItem(id: 'h-1', updatedAt: DateTime(2026, 7, 1)),
      );
      provider.updateProgressMemoryOnly(
        historyItem(id: 'h-2', updatedAt: DateTime(2026, 7, 3)),
      );

      expect(provider.watchHistory.map((e) => e.id).toList(), ['h-2', 'h-1']);
    });

    test('updatePlaybackProgressForItem notify=true 触发监听', () async {
      // 等待构造期发起的历史加载完成，避免后台通知干扰计数。
      await pumpEventQueue();
      var notified = 0;
      provider.addListener(() => notified++);

      provider.updatePlaybackProgressForItem(
        mediaItem(),
        position: const Duration(minutes: 5),
        notify: true,
      );

      expect(notified, 1);
    });

    test('clearPlaybackProgressForItem 移除进度', () {
      provider.updateProgressMemoryOnly(
        historyItem(position: const Duration(minutes: 5)),
      );
      expect(provider.playbackProgressFor(1), isNotNull);

      provider.clearPlaybackProgressForItem(mediaItem());
      expect(provider.playbackProgressFor(1), isNull);
    });
  });

  group('继续观看标记', () {
    test('markContinueWatchingItemMemoryOnly 登记剧集索引与续播 ID', () {
      final item = mediaItem(
        sourceId: 'ep-3',
        type: MediaType.series,
        seriesId: 's-9',
        indexNumber: 3,
      );

      provider.markContinueWatchingItemMemoryOnly(item, episodeIndex: 2);

      expect(provider.episodeIndexForItem(item), 2);
      // 续播 ID 以系列 ID 为键登记，返回该系列最近观看的分集 ID。
      final series = mediaItem(sourceId: 's-9', type: MediaType.series, seriesId: 's-9');
      expect(provider.resumePlayableItemIdForItem(series), 'ep-3');
      expect(provider.episodeIndexForItem(series), 2);
      expect(provider.continueWatchingMediaKeys, ['emby:s-9']);
    });

    test('continueWatchingMediaKeys 优先 seriesId，无则用条目 id', () {
      provider.markContinueWatchingItemMemoryOnly(mediaItem(sourceId: 'x-1'));
      provider.markContinueWatchingItemMemoryOnly(
        mediaItem(sourceId: 'ep-1', type: MediaType.series, seriesId: 's-1'),
      );

      expect(
        provider.continueWatchingMediaKeys.toSet(),
        {'emby:x-1', 'emby:s-1'},
      );
    });

    test('registerOptimisticSeekForItem 立即写入目标位置', () {
      provider.updateProgressMemoryOnly(
        historyItem(position: const Duration(minutes: 10)),
      );

      provider.registerOptimisticSeekForItem(
        mediaItem(),
        position: const Duration(minutes: 2),
      );

      expect(
        provider.playbackProgressFor(1)!.position,
        const Duration(minutes: 2),
      );
    });
  });

  group('initializeProgress 水合', () {
    test('有播放进度的条目被水合，无进度条目忽略', () {
      final withProgress = mediaItem(
        sourceId: 'm-1',
        progress: const MediaPlaybackProgress(
          position: Duration(minutes: 20),
          duration: Duration(minutes: 100),
        ),
      );
      final withoutProgress = mediaItem(sourceId: 'm-2');

      provider.initializeProgress([withProgress, withoutProgress]);

      expect(provider.playbackProgressForItem(withProgress), isNotNull);
      expect(provider.playbackProgressForItem(withoutProgress), isNull);
      expect(provider.inProgressCount, 1);
    });
  });

  group('轨道选择', () {
    test('setTrackSelectionForItem / trackSelectionForItem 往返', () {
      final item = mediaItem();

      provider.setTrackSelectionForItem(
        item,
        audioIndex: 2,
        subtitleIndex: -1,
        audioTitle: '英语 5.1',
        subtitleTitle: '关闭',
      );

      final selection = provider.trackSelectionForItem(item);
      expect(selection, isNotNull);
      expect(selection!.audioIndex, 2);
      expect(selection.subtitleIndex, -1);
      expect(selection.audioTitle, '英语 5.1');
    });

    test('TrackSelection JSON 往返与空字段省略', () {
      const selection = TrackSelection(audioIndex: 1, subtitleIndex: null);
      final json = selection.toJson();

      expect(json.containsKey('subtitle_index'), isFalse);
      expect(TrackSelection.fromJson(json).audioIndex, 1);
      expect(TrackSelection.fromJson(json).subtitleIndex, isNull);
    });
  });

  group('updateDependencies 服务器切换', () {
    test('命名空间变化清空收藏与轨道选择并重置历史', () async {
      final item = mediaItem();
      provider.toggleFavorite(item);
      provider.setTrackSelectionForItem(item, audioIndex: 1);

      final manager2 = MockMediaServiceManager();
      final repository2 = MockWatchHistoryRepository();
      when(() => manager2.getSavedConfig()).thenReturn(
        MediaServiceConfig(
          type: MediaServiceType.emby,
          serverUrl: 'https://other.local',
          username: 'bob',
          password: 'pw',
        ),
      );
      when(() => repository2.clearCachedHistory(any()))
          .thenAnswer((_) async {});
      when(() => repository2.getHistoryBySource(any()))
          .thenAnswer((_) async => const []);
      when(() => repository2.updateProgress(any())).thenAnswer((_) async {});

      provider.updateDependencies(
        manager: manager2,
        watchHistoryRepository: repository2,
      );
      await pumpEventQueue();

      expect(provider.favoriteItems, isEmpty);
      expect(provider.trackSelectionForItem(item), isNull);
      verify(() => repository2.clearCachedHistory(WatchSourceType.emby))
          .called(1);
    });
  });
}
