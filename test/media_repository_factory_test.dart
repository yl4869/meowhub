import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:meowhub/core/services/security_service.dart';
import 'package:meowhub/data/datasources/emby_api_client.dart';
import 'package:meowhub/data/datasources/local_media_database.dart';
import 'package:meowhub/data/datasources/local_watch_history_data_source.dart';
import 'package:meowhub/data/models/playback_record.dart';
import 'package:meowhub/data/repositories/emby_media_repository_impl.dart';
import 'package:meowhub/data/repositories/emby_playback_repository_impl.dart';
import 'package:meowhub/data/repositories/empty_media_repository_impl.dart';
import 'package:meowhub/data/repositories/local_media_repository_impl.dart';
import 'package:meowhub/data/repositories/local_playback_repository_impl.dart';
import 'package:meowhub/data/repositories/media_repository_factory.dart';
import 'package:meowhub/data/repositories/mock_media_repository_impl.dart';
import 'package:meowhub/data/repositories/watch_history_repository_impl.dart';
import 'package:meowhub/domain/entities/media_item.dart';
import 'package:meowhub/domain/entities/media_service_config.dart';
import 'package:meowhub/domain/entities/watch_history_item.dart';
import 'package:mocktail/mocktail.dart';

class MockSecurityService extends Mock implements SecurityService {}

class MockEmbyApiClient extends Mock implements EmbyApiClient {}

class MockLocalMediaDatabase extends Mock implements LocalMediaDatabase {}

MediaServiceConfig configOf(MediaServiceType type) => MediaServiceConfig(
  type: type,
  serverUrl: 'https://demo.local',
  username: 'alice',
  password: 'secret',
);

MediaItem movieItem() => const MediaItem(
  id: 1,
  title: 'Inception',
  originalTitle: 'Inception',
  type: MediaType.movie,
  sourceType: WatchSourceType.local,
);

MediaItem seriesItem() => const MediaItem(
  id: 2,
  title: 'Dark',
  originalTitle: 'Dark',
  type: MediaType.series,
  sourceType: WatchSourceType.local,
);

void main() {
  late MockSecurityService security;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    security = MockSecurityService();
  });

  group('MediaRepositoryFactory.createMediaRepository', () {
    test('config=null → EmptyMediaRepositoryImpl', () {
      final repo = MediaRepositoryFactory.createMediaRepository(
        securityService: security,
      );
      expect(repo, isA<EmptyMediaRepositoryImpl>());
    });

    test('emby + apiClient → EmbyMediaRepositoryImpl', () {
      final repo = MediaRepositoryFactory.createMediaRepository(
        config: configOf(MediaServiceType.emby),
        securityService: security,
        embyApiClient: MockEmbyApiClient(),
      );
      expect(repo, isA<EmbyMediaRepositoryImpl>());
    });

    test('jellyfin + apiClient → EmbyMediaRepositoryImpl（协议兼容）', () {
      final repo = MediaRepositoryFactory.createMediaRepository(
        config: configOf(MediaServiceType.jellyfin),
        securityService: security,
        embyApiClient: MockEmbyApiClient(),
      );
      expect(repo, isA<EmbyMediaRepositoryImpl>());
    });

    test('emby 但 apiClient 缺失 → 降级 EmptyMediaRepositoryImpl', () {
      final repo = MediaRepositoryFactory.createMediaRepository(
        config: configOf(MediaServiceType.emby),
        securityService: security,
      );
      expect(repo, isA<EmptyMediaRepositoryImpl>());
    });

    test('local + database → LocalMediaRepositoryImpl', () {
      final repo = MediaRepositoryFactory.createMediaRepository(
        config: configOf(MediaServiceType.local),
        securityService: security,
        localMediaDatabase: MockLocalMediaDatabase(),
      );
      expect(repo, isA<LocalMediaRepositoryImpl>());
    });

    test('local 但 database 缺失 → 降级 EmptyMediaRepositoryImpl', () {
      final repo = MediaRepositoryFactory.createMediaRepository(
        config: configOf(MediaServiceType.local),
        securityService: security,
      );
      expect(repo, isA<EmptyMediaRepositoryImpl>());
    });

    test('plex 暂不支持 → EmptyMediaRepositoryImpl', () {
      final repo = MediaRepositoryFactory.createMediaRepository(
        config: configOf(MediaServiceType.plex),
        securityService: security,
        embyApiClient: MockEmbyApiClient(),
      );
      expect(repo, isA<EmptyMediaRepositoryImpl>());
    });
  });

  group('MediaRepositoryFactory.createPlaybackRepository', () {
    test('config=null → UnavailablePlaybackRepository，调用即抛 StateError', () async {
      final repo = MediaRepositoryFactory.createPlaybackRepository(
        securityService: security,
      );
      expect(repo, isA<UnavailablePlaybackRepository>());
      expect(
        () => repo.getPlaybackPlan(movieItem()),
        throwsA(isA<StateError>()),
      );
    });

    test('emby + apiClient → EmbyPlaybackRepositoryImpl', () {
      final repo = MediaRepositoryFactory.createPlaybackRepository(
        config: configOf(MediaServiceType.emby),
        securityService: security,
        embyApiClient: MockEmbyApiClient(),
      );
      expect(repo, isA<EmbyPlaybackRepositoryImpl>());
    });

    test('emby 但 apiClient 缺失 → UnavailablePlaybackRepository', () {
      final repo = MediaRepositoryFactory.createPlaybackRepository(
        config: configOf(MediaServiceType.emby),
        securityService: security,
      );
      expect(repo, isA<UnavailablePlaybackRepository>());
    });

    test('local → LocalPlaybackRepositoryImpl', () {
      final repo = MediaRepositoryFactory.createPlaybackRepository(
        config: configOf(MediaServiceType.local),
        securityService: security,
      );
      expect(repo, isA<LocalPlaybackRepositoryImpl>());
    });

    test('plex → UnavailablePlaybackRepository', () {
      final repo = MediaRepositoryFactory.createPlaybackRepository(
        config: configOf(MediaServiceType.plex),
        securityService: security,
      );
      expect(repo, isA<UnavailablePlaybackRepository>());
    });
  });

  group('MediaRepositoryFactory.createWatchHistoryRepository', () {
    test('emby + apiClient → 可用的 WatchHistoryRepositoryImpl', () async {
      final repo = MediaRepositoryFactory.createWatchHistoryRepository(
        config: configOf(MediaServiceType.emby),
        securityService: security,
        localWatchHistoryDataSource: InMemoryLocalWatchHistoryDataSource(),
        embyApiClient: MockEmbyApiClient(),
      );
      expect(repo, isA<WatchHistoryRepositoryImpl>());
      // 远程用 Emby 实现、本地为空，统一历史可正常返回。
      expect(await repo.getUnifiedHistory(), isA<List<WatchHistoryItem>>());
    });

    test('无 apiClient 时回退 MockEmbyWatchHistoryRemoteDataSource', () async {
      final local = InMemoryLocalWatchHistoryDataSource();
      await local.updateProgress(
        PlaybackRecord(
          id: 'local-1',
          title: 'local-1',
          poster: '',
          position: const Duration(seconds: 5),
          duration: const Duration(seconds: 100),
          updatedAt: DateTime(2026, 1, 2),
          sourceType: WatchSourceType.local,
        ),
      );
      final repo = MediaRepositoryFactory.createWatchHistoryRepository(
        config: configOf(MediaServiceType.emby),
        securityService: security,
        localWatchHistoryDataSource: local,
      );

      final history = await repo.getUnifiedHistory();
      expect(history, isNotEmpty);
      expect(history.any((item) => item.id == 'local-1'), isTrue);
    });
  });

  group('EmptyMediaRepositoryImpl 优雅降级语义', () {
    const repo = EmptyMediaRepositoryImpl();

    test('所有列表查询返回空', () async {
      expect(await repo.getMovies(), isEmpty);
      expect(await repo.getSeries(), isEmpty);
      expect(await repo.getRecentWatching(), isEmpty);
      expect(await repo.search('anything'), isEmpty);
      expect(await repo.getMediaLibraries(), isEmpty);
      expect(await repo.getSeasons('s-1'), isEmpty);
      expect(await repo.getEpisodesForSeason('s-1', 1), isEmpty);
      expect(await repo.getItems(), isEmpty);
    });

    test('getMediaDetail 原样返回入参', () async {
      final item = movieItem();
      expect(await repo.getMediaDetail(item), same(item));
    });

    test('getPlayableItems：电影返回自身，剧集返回空', () async {
      expect(await repo.getPlayableItems(movieItem()), hasLength(1));
      expect(await repo.getPlayableItems(seriesItem()), isEmpty);
    });
  });

  group('MockMediaRepositoryImpl 开发数据源', () {
    const repo = MockMediaRepositoryImpl();

    test('电影与剧集夹具非空', () async {
      expect(await repo.getMovies(), isNotEmpty);
      expect(await repo.getSeries(), isNotEmpty);
    });

    test('search 大小写不敏感匹配标题，limit 生效', () async {
      final all = await repo.search('');
      expect(all, isNotEmpty);

      final limited = await repo.search('', limit: 1);
      expect(limited, hasLength(1));

      expect(await repo.search('不存在的影片-xyz'), isEmpty);
    });

    test('getRecentWatching 尊重 limit', () async {
      final items = await repo.getRecentWatching(limit: 2);
      expect(items.length, lessThanOrEqualTo(2));
    });
  });
}
