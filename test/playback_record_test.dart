import 'package:flutter_test/flutter_test.dart';

import 'package:meowhub/data/models/playback_record.dart';
import 'package:meowhub/domain/entities/watch_history_item.dart';

/// PlaybackRecord JSON 往返与实体互转测试。
void main() {
  PlaybackRecord record({
    int episodeIndex = 0,
    String? overview,
    int? year,
  }) {
    return PlaybackRecord(
      id: 'id-1',
      title: '标题',
      poster: 'poster.jpg',
      position: const Duration(seconds: 30),
      duration: const Duration(minutes: 2),
      updatedAt: DateTime.utc(2026, 1, 1, 12),
      sourceType: WatchSourceType.emby,
      episodeIndex: episodeIndex,
      overview: overview,
      year: year,
    );
  }

  test('JSON 往返保持全部字段', () {
    final original = record(episodeIndex: 3, overview: '简介', year: 2024);
    final restored = PlaybackRecord.fromJson(original.toJson());

    expect(restored.id, original.id);
    expect(restored.title, original.title);
    expect(restored.poster, original.poster);
    expect(restored.position, original.position);
    expect(restored.duration, original.duration);
    expect(restored.updatedAt, original.updatedAt);
    expect(restored.sourceType, original.sourceType);
    expect(restored.episodeIndex, 3);
    expect(restored.overview, '简介');
    expect(restored.year, 2024);
  });

  test('默认值字段在 JSON 中省略', () {
    final json = record().toJson();
    expect(json.containsKey('episode_index'), isFalse);
    expect(json.containsKey('overview'), isFalse);
    expect(json.containsKey('year'), isFalse);
  });

  test('fromJson 缺失字段安全降级', () {
    final restored = PlaybackRecord.fromJson(const {
      'id': 'x',
      'position_ms': 1000,
    });
    expect(restored.title, '');
    expect(restored.duration, Duration.zero);
    expect(restored.sourceType, WatchSourceType.emby); // 未知来源回退
    // 无法解析的时间回退到 epoch
    expect(restored.updatedAt, DateTime(2020));
  });

  test('fromWatchHistoryItem / toWatchHistoryItem 往返', () {
    final item = WatchHistoryItem(
      id: 'h1',
      title: 't',
      poster: 'p',
      position: const Duration(seconds: 1),
      duration: const Duration(seconds: 2),
      updatedAt: DateTime(2026, 2, 2),
      sourceType: WatchSourceType.local,
      seriesId: 's1',
      indexNumber: 4,
    );

    final record = PlaybackRecord.fromWatchHistoryItem(item);
    expect(record.id, 'h1');
    expect(record.seriesId, 's1');
    expect(record.indexNumber, 4);

    final back = record.toWatchHistoryItem();
    expect(back.id, item.id);
    expect(back.sourceType, item.sourceType);
    expect(back.position, item.position);
    expect(back.indexNumber, 4);
  });

  test('copyWith 哨兵语义：不传保持、传 null 清空', () {
    final r = record(overview: 'ov', year: 2020);

    final kept = r.copyWith(title: 'new');
    expect(kept.overview, 'ov');
    expect(kept.year, 2020);

    final cleared = r.copyWith(overview: null, year: null);
    expect(cleared.overview, isNull);
    expect(cleared.year, isNull);
    expect(cleared.title, '标题');
  });
}
