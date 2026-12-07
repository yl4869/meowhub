import 'package:flutter_test/flutter_test.dart';
import 'package:meowhub/domain/entities/playback_plan.dart';
import 'package:meowhub/domain/entities/track_selection.dart';

void main() {
  group('DurationRange.contains', () {
    const range = DurationRange(start: Duration(seconds: 10), end: Duration(seconds: 20));

    test('边界包含：start 与 end 均算命中', () {
      expect(range.contains(const Duration(seconds: 10)), isTrue);
      expect(range.contains(const Duration(seconds: 20)), isTrue);
    });

    test('区间内命中，区间外不命中', () {
      expect(range.contains(const Duration(seconds: 15)), isTrue);
      expect(range.contains(const Duration(seconds: 9)), isFalse);
      expect(range.contains(const Duration(seconds: 21)), isFalse);
    });
  });

  group('PlaybackPlan 默认值', () {
    const plan = PlaybackPlan(url: 'https://demo.local/stream');

    test('列表与 markers 默认为空，非转码', () {
      expect(plan.isTranscoding, isFalse);
      expect(plan.audioStreams, isEmpty);
      expect(plan.subtitleStreams, isEmpty);
      expect(plan.chapters, isEmpty);
      expect(plan.markers, isEmpty);
      expect(plan.videoInfo, isNull);
      expect(plan.playSessionId, isNull);
      expect(plan.mediaSourceId, isNull);
    });
  });

  group('PlaybackStream 默认值', () {
    const stream = PlaybackStream(index: 1, title: 'English');

    test('轨道标志位默认关闭', () {
      expect(stream.supportsExternalStream, isFalse);
      expect(stream.isDefault, isFalse);
      expect(stream.isExternal, isFalse);
      expect(stream.isTextSubtitleStream, isFalse);
      expect(stream.channels, isNull);
      expect(stream.bitrate, isNull);
      expect(stream.deliveryUrl, isNull);
    });
  });

  group('PlaybackVideoInfo 默认值', () {
    const info = PlaybackVideoInfo();

    test('尺寸/码率为空，非转码', () {
      expect(info.width, isNull);
      expect(info.height, isNull);
      expect(info.sourceWidth, isNull);
      expect(info.sourceHeight, isNull);
      expect(info.bitrate, isNull);
      expect(info.codec, isNull);
      expect(info.isTranscoding, isFalse);
    });
  });

  group('TrackSelectionRequest', () {
    test('字幕关闭用 subtitleIndex=null/-1 表达，subtitleIsText 决定渲染路径', () {
      const off = TrackSelectionRequest(subtitleIsText: true);
      expect(off.subtitleIndex, isNull);
      expect(off.audioIndex, isNull);

      const offBySentinel = TrackSelectionRequest(
        subtitleIndex: -1,
        subtitleIsText: false,
      );
      expect(offBySentinel.subtitleIndex, -1);
      expect(offBySentinel.subtitleIsText, isFalse);
    });
  });
}
