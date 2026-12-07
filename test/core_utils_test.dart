import 'package:flutter_test/flutter_test.dart';

import 'package:meowhub/core/utils/emby_ticks.dart' as core;
import 'package:meowhub/data/utils/emby_ticks.dart' as data;
import 'package:meowhub/domain/utils/id_generator.dart';
import 'package:meowhub/providers/stable_id.dart';
import 'package:meowhub/ui/atoms/duration_formatter.dart';

/// 基础工具测试：Emby Ticks 换算（core/data 两套实现）、稳定 ID 哈希、时长格式化。
void main() {
  group('core/utils emby_ticks', () {
    test('durationToEmbyTicks 换算', () {
      expect(core.durationToEmbyTicks(const Duration(seconds: 1)), 10000000);
      expect(core.durationToEmbyTicks(const Duration(milliseconds: 500)), 5000000);
    });

    test('embyTicksToDuration 换算与空值保护', () {
      expect(core.embyTicksToDuration(10000000), const Duration(seconds: 1));
      expect(core.embyTicksToDuration(null), Duration.zero);
      expect(core.embyTicksToDuration(0), Duration.zero);
      expect(core.embyTicksToDuration(-5), Duration.zero);
    });

    test('durationFromEmbyTicks 与 embyTicksToDuration 一致', () {
      expect(
        core.durationFromEmbyTicks(15000000),
        core.embyTicksToDuration(15000000),
      );
    });
  });

  group('data/utils emby_ticks', () {
    test('常量定义', () {
      expect(data.embyTicksPerSecond, 10000000);
      expect(data.embyTicksPerMicrosecond, 10);
    });

    test('durationFromEmbyTicks 换算与负值保护', () {
      expect(data.durationFromEmbyTicks(10000000), const Duration(seconds: 1));
      expect(data.durationFromEmbyTicks(0), Duration.zero);
      expect(data.durationFromEmbyTicks(-1), Duration.zero);
    });

    test('durationToEmbyTicks 非正时归零', () {
      expect(data.durationToEmbyTicks(Duration.zero), 0);
      expect(data.durationToEmbyTicks(const Duration(seconds: -3)), 0);
      expect(data.durationToEmbyTicks(const Duration(seconds: 2)), 20000000);
    });

    test('embyTicksToDuration 接受 num 并四舍五入', () {
      expect(data.embyTicksToDuration(10000000), const Duration(seconds: 1));
      expect(data.embyTicksToDuration(null), Duration.zero);
      // 10000001 ticks = 1000000.1 us -> round 到 1000000 us
      expect(data.embyTicksToDuration(10000001), const Duration(seconds: 1));
    });
  });

  group('MediaIdGenerator.stableHash', () {
    test('纯数字字符串直接解析为 int', () {
      expect(MediaIdGenerator.stableHash('12345'), 12345);
      expect(MediaIdGenerator.stableHash('0'), 0);
    });

    test('非数字字符串产生稳定正整数哈希', () {
      final h1 = MediaIdGenerator.stableHash('/sdcard/movies/a.mp4');
      final h2 = MediaIdGenerator.stableHash('/sdcard/movies/a.mp4');
      expect(h1, h2);
      expect(h1, greaterThan(0));
    });

    test('不同输入产生不同哈希', () {
      expect(
        MediaIdGenerator.stableHash('alpha'),
        isNot(MediaIdGenerator.stableHash('beta')),
      );
    });

    test('StableId.hash 与 MediaIdGenerator 一致', () {
      expect(
        StableId.hash('some-path'),
        MediaIdGenerator.stableHash('some-path'),
      );
    });
  });

  group('formatDurationLabel', () {
    test('分钟秒格式', () {
      expect(formatDurationLabel(const Duration(seconds: 65)), '01:05');
      expect(formatDurationLabel(Duration.zero), '00:00');
    });

    test('小时格式补零', () {
      expect(
        formatDurationLabel(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '01:02:03',
      );
    });

    test('超过一小时不溢出到分钟', () {
      expect(
        formatDurationLabel(const Duration(hours: 2)),
        '02:00:00',
      );
    });
  });
}
