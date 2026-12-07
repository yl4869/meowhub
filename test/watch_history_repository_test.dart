import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:meowhub/data/datasources/emby_watch_history_remote_data_source.dart';
import 'package:meowhub/data/datasources/local_watch_history_data_source.dart';
import 'package:meowhub/data/models/emby/emby_resume_item_dto.dart';
import 'package:meowhub/data/models/playback_record.dart';
import 'package:meowhub/data/repositories/watch_history_repository_impl.dart';
import 'package:meowhub/domain/entities/watch_history_item.dart';

/// 观看历史仓储测试：Emby 远程 + 本地合并、按 updatedAt 降序、
/// 远程失败回退本地、进度合并策略。
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  PlaybackRecord localRecord(
    String id, {
    Duration position = const Duration(seconds: 5),
    Duration duration = const Duration(seconds: 100),
    DateTime? updatedAt,
    WatchSourceType sourceType = WatchSourceType.emby,
  }) {
    return PlaybackRecord(
      id: id,
      title: 'local-$id',
      poster: 'poster-$id',
      position: position,
      duration: duration,
      updatedAt: updatedAt ?? DateTime(2026, 1, 1),
      sourceType: sourceType,
    );
  }

  EmbyResumeItemDto remoteDto(
    String id, {
    int positionTicks = 0,
    int runTimeTicks = 100000000,
    String? lastPlayedDate,
  }) {
    return EmbyResumeItemDto(
      id: id,
      name: 'remote-$id',
      playbackPositionTicks: positionTicks,
      runTimeTicks: runTimeTicks,
      lastPlayedDate: lastPlayedDate,
    );
  }

  test('统一历史：Emby + 本地 按 updatedAt 降序合并', () async {
    final local = InMemoryLocalWatchHistoryDataSource();
    await local.updateProgress(
      localRecord('local-1', updatedAt: DateTime(2026, 1, 2),
          sourceType: WatchSourceType.local),
    );
    final repo = WatchHistoryRepositoryImpl(
      embyRemoteDataSource: MockEmbyWatchHistoryRemoteDataSource(),
      localDataSource: local,
    );

    final history = await repo.getUnifiedHistory();
    expect(history, hasLength(1));
    expect(history.first.sourceType, WatchSourceType.local);
  });

  test('远程历史与本地历史合并后降序排列', () async {
    final local = InMemoryLocalWatchHistoryDataSource();
    await local.updateProgress(
      localRecord('e1', updatedAt: DateTime(2026, 1, 1)),
    );
    final repo = WatchHistoryRepositoryImpl(
      embyRemoteDataSource: _FakeRemote([
        remoteDto('e2', lastPlayedDate: '2026-01-03T00:00:00Z'),
      ]),
      localDataSource: local,
    );

    final history = await repo.getUnifiedHistory();
    expect(history, hasLength(2));
    expect(history.first.id, 'e2'); // 更新时间更新的在前
  });

  test('远程失败时回退本地缓存', () async {
    final local = InMemoryLocalWatchHistoryDataSource();
    await local.updateProgress(
      localRecord('e1', updatedAt: DateTime(2026, 1, 1)),
    );
    final repo = WatchHistoryRepositoryImpl(
      embyRemoteDataSource: _FailingRemote(),
      localDataSource: local,
    );

    final history = await repo.getUnifiedHistory();
    expect(history, hasLength(1));
    expect(history.first.id, 'e1');
    expect(history.first.title, 'local-e1');
  });

  test('同 id 合并：本地进度优先、字段互补', () async {
    final local = InMemoryLocalWatchHistoryDataSource();
    await local.updateProgress(
      PlaybackRecord(
        id: 'e1',
        title: 'local-title',
        poster: '',
        position: const Duration(seconds: 30),
        duration: Duration.zero,
        updatedAt: DateTime(2026, 1, 2), // 本地更新
        sourceType: WatchSourceType.emby,
      ),
    );
    final repo = WatchHistoryRepositoryImpl(
      embyRemoteDataSource: _FakeRemote([
        remoteDto(
          'e1',
          positionTicks: 10000000, // 1s
          runTimeTicks: 200000000, // 20s
          lastPlayedDate: '2026-01-01T00:00:00Z',
        ),
      ]),
      localDataSource: local,
    );

    final history = await repo.getUnifiedHistory();
    expect(history, hasLength(1));
    final merged = history.first;
    expect(merged.title, 'local-title'); // 本地非空标题优先
    expect(merged.position, const Duration(seconds: 30)); // 本地进度更新
    expect(merged.duration, const Duration(seconds: 20)); // 远程时长补位
  });

  test('startProgress 仅对 Emby 条目上报远程', () async {
    final remote = _RecordingRemote();
    final repo = WatchHistoryRepositoryImpl(
      embyRemoteDataSource: remote,
      localDataSource: InMemoryLocalWatchHistoryDataSource(),
    );

    final embyItem = WatchHistoryItem(
      id: 'e1',
      title: 't',
      poster: 'p',
      position: const Duration(seconds: 1),
      duration: const Duration(seconds: 10),
      updatedAt: DateTime(2026),
      sourceType: WatchSourceType.emby,
    );
    final localItem = embyItem.copyWith(
      id: 'l1',
      sourceType: WatchSourceType.local,
    );

    await repo.startPlayback(embyItem);
    await repo.startPlayback(localItem);

    expect(remote.startCalls, ['e1']);
  });

  test('本地数据源：进度合并取最大值并按时间排序', () async {
    final local = InMemoryLocalWatchHistoryDataSource();
    await local.updateProgress(
      localRecord('a', position: const Duration(seconds: 5),
          updatedAt: DateTime(2026, 1, 1)),
    );
    await local.updateProgress(
      localRecord('a', position: const Duration(seconds: 2),
          updatedAt: DateTime(2026, 1, 2)),
    );

    final history = await local.getHistory();
    expect(history, hasLength(1));
    // 合并时 position/duration 取 max
    expect(history.first.position, const Duration(seconds: 5));
    // updatedAt 取较新
    expect(history.first.updatedAt, DateTime(2026, 1, 2));
  });

  test('clearHistoryForSource 只清对应来源', () async {
    final local = InMemoryLocalWatchHistoryDataSource();
    await local.updateProgress(
      localRecord('e1', sourceType: WatchSourceType.emby),
    );
    await local.updateProgress(
      localRecord('l1', sourceType: WatchSourceType.local),
    );

    await local.clearHistoryForSource(WatchSourceType.emby);
    final history = await local.getHistory();
    expect(history, hasLength(1));
    expect(history.first.sourceType, WatchSourceType.local);
  });
}

class _FakeRemote implements EmbyWatchHistoryRemoteDataSource {
  _FakeRemote(this.items);
  final List<EmbyResumeItemDto> items;

  @override
  Future<List<EmbyResumeItemDto>> getContinueWatching() async => items;

  @override
  Future<void> startPlayback({
    required String itemId,
    required Duration position,
    required Duration duration,
    String? playSessionId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {}

  @override
  Future<void> updateProgress({
    required String itemId,
    required Duration position,
    required Duration duration,
    String? playSessionId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {}

  @override
  Future<void> stopPlayback({
    required String itemId,
    required Duration position,
    required Duration duration,
    String? playSessionId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {}
}

class _FailingRemote implements EmbyWatchHistoryRemoteDataSource {
  @override
  Future<List<EmbyResumeItemDto>> getContinueWatching() async =>
      throw Exception('network down');

  @override
  Future<void> startPlayback({
    required String itemId,
    required Duration position,
    required Duration duration,
    String? playSessionId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {}

  @override
  Future<void> updateProgress({
    required String itemId,
    required Duration position,
    required Duration duration,
    String? playSessionId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {}

  @override
  Future<void> stopPlayback({
    required String itemId,
    required Duration position,
    required Duration duration,
    String? playSessionId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {}
}

class _RecordingRemote extends _FakeRemote {
  _RecordingRemote() : super(const []);
  final List<String> startCalls = [];

  @override
  Future<void> startPlayback({
    required String itemId,
    required Duration position,
    required Duration duration,
    String? playSessionId,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {
    startCalls.add(itemId);
  }
}
