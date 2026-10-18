import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:meowhub/core/persistence/file_source_store.dart';
import 'package:meowhub/core/services/security_service.dart';
import 'package:meowhub/data/datasources/emby_watch_history_remote_data_source.dart';
import 'package:meowhub/data/datasources/local_media_database.dart';
import 'package:meowhub/data/datasources/local_watch_history_data_source.dart';
import 'package:meowhub/data/repositories/media_service_manager_impl.dart';
import 'package:meowhub/data/repositories/watch_history_repository_impl.dart';
import 'package:meowhub/data/services/local_media_maintainer.dart';
import 'package:meowhub/domain/entities/media_item.dart';
import 'package:meowhub/domain/entities/media_library_info.dart';
import 'package:meowhub/domain/entities/playback_plan.dart';
import 'package:meowhub/domain/entities/season_info.dart';
import 'package:meowhub/domain/entities/watch_history_item.dart';
import 'package:meowhub/domain/repositories/i_media_maintainer.dart';
import 'package:meowhub/domain/repositories/i_media_repository.dart';
import 'package:meowhub/domain/repositories/playback_repository.dart';
import 'package:meowhub/providers/app_provider.dart';
import 'package:meowhub/providers/media_detail_provider.dart';
import 'package:meowhub/providers/media_library_provider.dart';
import 'package:meowhub/providers/media_with_user_data_provider.dart';
import 'package:meowhub/providers/user_data_provider.dart';
import 'package:meowhub/ui/responsive/media_detail_view.dart';

class _EmptyMediaRepository implements IMediaRepository {
  _EmptyMediaRepository(this.item);

  final MediaItem item;

  @override
  Future<List<MediaItem>> getMovies() async => const [];

  @override
  Future<List<MediaItem>> getSeries() async => const [];

  @override
  Future<MediaItem> getMediaDetail(MediaItem item) async => this.item;

  @override
  Future<List<MediaItem>> getPlayableItems(MediaItem item) async => const [];

  @override
  Future<List<MediaItem>> getRecentWatching({int limit = 50}) async =>
      const [];

  @override
  Future<List<MediaLibraryInfo>> getMediaLibraries() async => const [];

  @override
  Future<List<SeasonInfo>> getSeasons(String seriesId) async => const [];

  @override
  Future<List<MediaItem>> getEpisodesForSeason(
    String seriesId,
    int seasonNumber,
  ) async => const [];

  @override
  Future<List<MediaItem>> search(String query, {int limit = 50}) async =>
      const [];

  @override
  Future<List<MediaItem>> getItems({
    String? libraryId,
    String? includeItemTypes,
    int? limit,
    int? startIndex,
    String? sortBy,
    String? sortOrder,
  }) async => const [];
}

class _UnavailablePlaybackRepository implements PlaybackRepository {
  const _UnavailablePlaybackRepository();

  @override
  Future<PlaybackPlan> getPlaybackPlan(
    MediaItem item, {
    int? maxStreamingBitrate,
    bool? requireAvc,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    String? playSessionId,
    bool preferTranscoding = false,
  }) async {
    throw UnimplementedError('测试中不应请求播放计划');
  }
}

void main() {
  testWidgets('空季剧集详情页不崩溃并显示空态', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();
    final manager = MediaServiceManagerImpl(preferences: preferences);
    final watchHistoryRepository = WatchHistoryRepositoryImpl(
      embyRemoteDataSource: MockEmbyWatchHistoryRemoteDataSource(),
      localDataSource: InMemoryLocalWatchHistoryDataSource(),
    );
    final series = MediaItem(
      id: 1,
      title: '测试剧集',
      originalTitle: 'Test Series',
      type: MediaType.series,
      sourceType: WatchSourceType.emby,
      sourceId: 's1',
    );
    final mediaRepository = _EmptyMediaRepository(series);
    final maintainer = LocalMediaMaintainer(database: LocalMediaDatabase());

    final userDataProvider = UserDataProvider(
      mediaServiceManager: manager,
      watchHistoryRepository: watchHistoryRepository,
    );
    final mediaLibraryProvider = MediaLibraryProvider(
      mediaRepository: mediaRepository,
      mediaMaintainer: maintainer,
    );
    final detailProvider = MediaDetailProvider(
      userDataProvider: userDataProvider,
      playbackRepository: const _UnavailablePlaybackRepository(),
      mediaRepository: mediaRepository,
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: userDataProvider),
          ChangeNotifierProvider.value(value: mediaLibraryProvider),
          ChangeNotifierProvider.value(value: detailProvider),
          ChangeNotifierProvider(
            create: (_) => MediaWithUserDataProvider(
              mediaLibraryProvider: mediaLibraryProvider,
              userDataProvider: userDataProvider,
            ),
          ),
          ChangeNotifierProvider(
            create: (_) => AppProvider(
              mediaServiceManager: manager,
              fileSourceStore: FileSourceStore(),
              initialServers: const [],
              initialSelectedServerId: null,
            ),
          ),
          Provider<IMediaRepository>.value(value: mediaRepository),
          Provider<PlaybackRepository>.value(
            value: const _UnavailablePlaybackRepository(),
          ),
          Provider<IMediaMaintainer>.value(value: maintainer),
          Provider<SecurityService>.value(
            value: SecurityService(preferences: preferences),
          ),
        ],
        child: MaterialApp(
          home: MediaDetailView(
            mediaItem: MediaItem(
              id: 1,
              title: '测试剧集',
              originalTitle: 'Test Series',
              type: MediaType.series,
              sourceType: WatchSourceType.emby,
              sourceId: 's1',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // 空季场景：旧实现会因 clamp(0, -1)/索引越界抛异常，这里要求正常渲染空态。
    expect(tester.takeException(), isNull);
    expect(find.text('本季暂无剧集'), findsOneWidget);
  });
}
