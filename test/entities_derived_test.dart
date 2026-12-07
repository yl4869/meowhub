import 'package:flutter_test/flutter_test.dart';

import 'package:meowhub/domain/entities/media_item.dart';
import 'package:meowhub/domain/entities/watch_history_item.dart';

/// 实体派生值测试：MediaType 归一化、播放进度比例、历史条目进度与唯一键。
void main() {
  group('MediaType.fromValue', () {
    test('剧集类值归一为 series', () {
      for (final v in ['Series', 'Episode', 'TV', 'tv_series', 'tvseries', 'show']) {
        expect(MediaType.fromValue(v), MediaType.series, reason: v);
      }
    });

    test('其他值归一为 movie', () {
      expect(MediaType.fromValue('Movie'), MediaType.movie);
      expect(MediaType.fromValue('BoxSet'), MediaType.movie);
      expect(MediaType.fromValue(null), MediaType.movie);
    });
  });

  group('MediaPlaybackProgress.fraction', () {
    test('正常比例', () {
      const p = MediaPlaybackProgress(
        position: Duration(seconds: 30),
        duration: Duration(seconds: 100),
      );
      expect(p.fraction, closeTo(0.3, 0.0001));
    });

    test('零时长返回 0', () {
      const p = MediaPlaybackProgress(
        position: Duration(seconds: 30),
        duration: Duration.zero,
      );
      expect(p.fraction, 0);
    });

    test('进度越界时钳制到 [0,1]', () {
      const over = MediaPlaybackProgress(
        position: Duration(seconds: 200),
        duration: Duration(seconds: 100),
      );
      expect(over.fraction, 1.0);
    });
  });

  group('WatchHistoryItem', () {
    WatchHistoryItem item({
      Duration position = const Duration(seconds: 10),
      Duration duration = const Duration(seconds: 100),
    }) {
      return WatchHistoryItem(
        id: 'abc',
        title: 'T',
        poster: 'p',
        position: position,
        duration: duration,
        updatedAt: DateTime(2026, 1, 1),
        sourceType: WatchSourceType.emby,
      );
    }

    test('uniqueKey 带来源前缀', () {
      expect(item().uniqueKey, 'emby:abc');
    });

    test('progressFraction 正常与边界', () {
      expect(item().progressFraction, closeTo(0.1, 0.0001));
      expect(item(duration: Duration.zero).progressFraction, 0);
      expect(
        item(position: const Duration(seconds: 500)).progressFraction,
        1.0,
      );
    });

    test('copyWith 可显式置空可选字段', () {
      final full = WatchHistoryItem(
        id: 'x',
        title: 'T',
        poster: 'p',
        position: Duration.zero,
        duration: Duration.zero,
        updatedAt: DateTime(2026),
        sourceType: WatchSourceType.local,
        overview: 'ov',
        year: 2020,
      );
      final cleared = full.copyWith(overview: null, year: null);
      expect(cleared.overview, isNull);
      expect(cleared.year, isNull);
      expect(cleared.title, 'T');

      final kept = full.copyWith(title: 'T2');
      expect(kept.overview, 'ov');
      expect(kept.year, 2020);
    });
  });
}
