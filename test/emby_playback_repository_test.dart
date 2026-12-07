import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowhub/core/services/security_service.dart';
import 'package:meowhub/data/datasources/emby_api_client.dart';
import 'package:meowhub/data/models/emby/emby_media_item_dto.dart';
import 'package:meowhub/data/models/emby/emby_playback_info_dto.dart';
import 'package:meowhub/data/repositories/emby_playback_repository_impl.dart';
import 'package:meowhub/domain/entities/media_item.dart';
import 'package:meowhub/domain/entities/watch_history_item.dart';
import 'package:mocktail/mocktail.dart';

class MockEmbyApiClient extends Mock implements EmbyApiClient {}

class MockSecurityService extends Mock implements SecurityService {}

Map<String, dynamic> videoStream({
  int index = 0,
  String codec = 'h264',
  int width = 1920,
  int height = 1080,
  int bitrate = 8000000,
}) {
  return {
    'Index': index,
    'Type': 'Video',
    'Codec': codec,
    'Width': width,
    'Height': height,
    'BitRate': bitrate,
  };
}

Map<String, dynamic> audioStream({
  int index = 1,
  String? title,
  String? displayTitle,
  String? language,
  String? displayLanguage,
  String? codec = 'aac',
  int? channels = 6,
  int? bitrate = 384000,
  bool isDefault = false,
}) {
  return {
    'Index': index,
    'Type': 'Audio',
    'Title': ?title,
    'DisplayTitle': ?displayTitle,
    'Language': ?language,
    'DisplayLanguage': ?displayLanguage,
    'Codec': ?codec,
    'Channels': ?channels,
    'BitRate': ?bitrate,
    'IsDefault': isDefault,
  };
}

Map<String, dynamic> subtitleStream({
  int index = 2,
  String? codec = 'subrip',
  String? title,
  String? language,
  String? deliveryUrl,
  String? deliveryMethod,
  String? subtitleLocationType,
  bool isExternal = false,
  bool isTextSubtitleStream = true,
  bool supportsExternalStream = true,
  bool isDefault = false,
}) {
  return {
    'Index': index,
    'Type': 'Subtitle',
    'Codec': ?codec,
    'Title': ?title,
    'Language': ?language,
    'DeliveryUrl': ?deliveryUrl,
    'DeliveryMethod': ?deliveryMethod,
    'SubtitleLocationType': ?subtitleLocationType,
    'IsExternal': isExternal,
    'IsTextSubtitleStream': isTextSubtitleStream,
    'SupportsExternalStream': supportsExternalStream,
    'IsDefault': isDefault,
  };
}

Map<String, dynamic> mediaSource({
  String id = 'src-1',
  bool supportsDirectPlay = true,
  String? directStreamUrl,
  String? transcodingUrl,
  int? bitrate,
  List<Map<String, dynamic>> streams = const [],
  List<Map<String, dynamic>>? chapters,
  List<Map<String, dynamic>>? markers,
}) {
  return {
    'Id': id,
    'SupportsDirectPlay': supportsDirectPlay,
    'DirectStreamUrl': ?directStreamUrl,
    'TranscodingUrl': ?transcodingUrl,
    'Bitrate': ?bitrate,
    'MediaStreams': streams,
    'Chapters': ?chapters,
    'Markers': ?markers,
  };
}

EmbyPlaybackInfoDto playbackInfo({
  List<Map<String, dynamic>> sources = const [],
  String? playSessionId,
  String? transcodingUrl,
}) {
  return EmbyPlaybackInfoDto.fromJson({
    'MediaSources': sources,
    'PlaySessionId': playSessionId,
    'TranscodingUrl': transcodingUrl,
  });
}

MediaItem buildItem() => const MediaItem(
  id: 1,
  title: 'Inception',
  originalTitle: 'Inception',
  type: MediaType.movie,
  sourceType: WatchSourceType.emby,
  sourceId: 'item-1',
);

void main() {
  late MockEmbyApiClient api;
  late MockSecurityService security;
  late EmbyPlaybackRepositoryImpl repository;

  const namespace = 'emby:https://demo.local:alice';

  setUp(() {
    api = MockEmbyApiClient();
    security = MockSecurityService();
    repository = EmbyPlaybackRepositoryImpl(
      apiClient: api,
      securityService: security,
    );
    EmbyPlaybackRepositoryImpl.clearPlaybackPlanCache();

    when(() => api.securityNamespace).thenReturn(namespace);
    when(() => api.serverUrl).thenReturn('https://demo.local');
    when(() => security.readAccessToken(namespace: namespace))
        .thenAnswer((_) async => 'token-abc');
    when(() => security.readUserId(namespace: namespace))
        .thenAnswer((_) async => 'user-9');
    when(() => api.getMediaItemDetail(any())).thenAnswer(
      (_) async => EmbyMediaItemDto(id: 'item-1', name: 'Inception'),
    );
    when(
      () => api.buildSubtitleVttUrl(
        itemId: any(named: 'itemId'),
        streamIndex: any(named: 'streamIndex'),
        mediaSourceId: any(named: 'mediaSourceId'),
        deliveryUrl: any(named: 'deliveryUrl'),
        playSessionId: any(named: 'playSessionId'),
      ),
    ).thenAnswer((_) async => 'VTT_SENTINEL');
    when(
      () => api.buildSubtitleStreamUrl(
        itemId: any(named: 'itemId'),
        streamIndex: any(named: 'streamIndex'),
        mediaSourceId: any(named: 'mediaSourceId'),
        deliveryUrl: any(named: 'deliveryUrl'),
        codec: any(named: 'codec'),
        playSessionId: any(named: 'playSessionId'),
      ),
    ).thenAnswer((invocation) async {
      final codec = invocation.namedArguments[#codec] as String?;
      return 'STREAM_SENTINEL:${codec ?? 'vtt'}';
    });
    when(
      () => api.getPlaybackInfo(
        itemId: any(named: 'itemId'),
        maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
        requireAvc: any(named: 'requireAvc'),
        audioStreamIndex: any(named: 'audioStreamIndex'),
        subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
        mediaSourceId: any(named: 'mediaSourceId'),
        playSessionId: any(named: 'playSessionId'),
        deviceProfile: any(named: 'deviceProfile'),
        preferTranscoding: any(named: 'preferTranscoding'),
      ),
    ).thenAnswer((_) async => playbackInfo());
  });

  void stubPlaybackInfo(EmbyPlaybackInfoDto Function() builder) {
    when(
      () => api.getPlaybackInfo(
        itemId: any(named: 'itemId'),
        maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
        requireAvc: any(named: 'requireAvc'),
        audioStreamIndex: any(named: 'audioStreamIndex'),
        subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
        mediaSourceId: any(named: 'mediaSourceId'),
        playSessionId: any(named: 'playSessionId'),
        deviceProfile: any(named: 'deviceProfile'),
        preferTranscoding: any(named: 'preferTranscoding'),
      ),
    ).thenAnswer((_) async => builder());
  }

  group('播放 URL 决策', () {
    test('有 DirectStreamUrl 时直连并附加凭据参数', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          playSessionId: 'ps-info',
          sources: [
            mediaSource(
              directStreamUrl: '/emby/Videos/item1/direct',
              streams: [videoStream(), audioStream()],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.isTranscoding, isFalse);
      expect(plan.mediaSourceId, 'src-1');
      expect(plan.playSessionId, 'ps-info');
      final uri = Uri.parse(plan.url);
      expect(uri.path, '/emby/Videos/item1/direct');
      expect(uri.queryParameters['api_key'], 'token-abc');
      expect(uri.queryParameters['UserId'], 'user-9');
      expect(uri.queryParameters['MediaSourceId'], 'src-1');
      expect(uri.queryParameters['PlaySessionId'], 'ps-info');
    });

    test('无 DirectStreamUrl 时回退客户端直连 stream 地址', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(streams: [videoStream()]),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.isTranscoding, isFalse);
      final uri = Uri.parse(plan.url);
      expect(uri.path, '/emby/Videos/item-1/stream');
      expect(uri.queryParameters['Static'], 'true');
      expect(uri.queryParameters['api_key'], 'token-abc');
      expect(uri.queryParameters['MediaSourceId'], 'src-1');
    });

    test('跨源绝对地址原样返回，不泄露 api_key', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              directStreamUrl: 'https://cdn.third-party.dev/stream.m3u8',
              streams: [videoStream()],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.url, 'https://cdn.third-party.dev/stream.m3u8');
      expect(plan.url.contains('api_key'), isFalse);
      expect(plan.url.contains('PlaySessionId'), isFalse);
    });

    test('码率超限时转码并携带轨道选择参数', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          playSessionId: 'ps-1',
          sources: [
            mediaSource(
              bitrate: 8000000,
              transcodingUrl: '/emby/videos/hls1/master.m3u8',
              streams: [videoStream(), audioStream(index: 1), audioStream(index: 2)],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(
        buildItem(),
        maxStreamingBitrate: 1000000,
        audioStreamIndex: 2,
        subtitleStreamIndex: -1,
      );

      expect(plan.isTranscoding, isTrue);
      final uri = Uri.parse(plan.url);
      expect(uri.path, '/emby/videos/hls1/master.m3u8');
      expect(uri.queryParameters['AudioStreamIndex'], '2');
      // -1 归一化为 null，不应附加 SubtitleStreamIndex。
      expect(uri.queryParameters.containsKey('SubtitleStreamIndex'), isFalse);
      expect(uri.queryParameters['api_key'], 'token-abc');
    });

    test('内嵌图像字幕强制走服务端烧录转码', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              transcodingUrl: '/emby/videos/hls2/master.m3u8',
              streams: [
                videoStream(),
                subtitleStream(
                  index: 3,
                  codec: 'pgs',
                  isTextSubtitleStream: false,
                  subtitleLocationType: 'InternalStream',
                ),
              ],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(
        buildItem(),
        subtitleStreamIndex: 3,
      );

      expect(plan.isTranscoding, isTrue);
      expect(plan.url, contains('/emby/videos/hls2/master.m3u8'));
    });

    test('多 source 时优先选择 supportsDirectPlay 的 source', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              id: 'transcode-only',
              supportsDirectPlay: false,
              transcodingUrl: '/emby/videos/hls3/master.m3u8',
              streams: [videoStream()],
            ),
            mediaSource(
              id: 'direct-capable',
              directStreamUrl: '/emby/Videos/item1/direct2',
              streams: [videoStream()],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.mediaSourceId, 'direct-capable');
      expect(plan.isTranscoding, isFalse);
    });

    test('audioStreamIndex 匹配不到时回退全部候选', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              directStreamUrl: '/emby/Videos/item1/direct',
              streams: [videoStream()],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(
        buildItem(),
        audioStreamIndex: 7,
      );

      expect(plan.isTranscoding, isFalse);
      expect(plan.url, contains('/emby/Videos/item1/direct'));
    });

    test('无 media source 时抛出 StateError', () async {
      stubPlaybackInfo(() => playbackInfo(sources: const []));

      await expectLater(
        repository.getPlaybackPlan(buildItem()),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('字幕轨道映射', () {
    test('内嵌字幕走内建选择，deliveryUrl 为空', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              streams: [
                videoStream(),
                subtitleStream(
                  index: 2,
                  codec: 'subrip',
                  subtitleLocationType: 'InternalStream',
                ),
              ],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.subtitleStreams, hasLength(1));
      expect(plan.subtitleStreams.single.deliveryUrl, isNull);
      verifyNever(
        () => api.buildSubtitleStreamUrl(
          itemId: any(named: 'itemId'),
          streamIndex: any(named: 'streamIndex'),
          mediaSourceId: any(named: 'mediaSourceId'),
          deliveryUrl: any(named: 'deliveryUrl'),
          codec: any(named: 'codec'),
          playSessionId: any(named: 'playSessionId'),
        ),
      );
    });

    test('外部文本字幕保留直连 deliveryUrl 并补 api_key', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              streams: [
                videoStream(),
                subtitleStream(
                  index: 4,
                  isExternal: true,
                  deliveryUrl: '/emby/Videos/item1/Subtitles/4/0/Stream.vtt',
                ),
              ],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(
        buildItem(),
        playSessionId: 'ps-ext',
      );

      final delivery = plan.subtitleStreams.single.deliveryUrl;
      expect(delivery, isNotNull);
      final uri = Uri.parse(delivery!);
      expect(uri.queryParameters['api_key'], 'token-abc');
      expect(uri.queryParameters['PlaySessionId'], 'ps-ext');
    });

    test('deliveryMethod=encode 的烧录字幕改走 VTT 转码地址', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          playSessionId: 'ps-burn',
          sources: [
            mediaSource(
              streams: [
                videoStream(),
                subtitleStream(
                  index: 5,
                  codec: 'mov_text',
                  isTextSubtitleStream: false,
                  deliveryMethod: 'Encode',
                ),
              ],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.subtitleStreams.single.deliveryUrl, 'VTT_SENTINEL');
      verify(
        () => api.buildSubtitleVttUrl(
          itemId: 'item-1',
          streamIndex: 5,
          mediaSourceId: 'src-1',
          deliveryUrl: any(named: 'deliveryUrl'),
          playSessionId: 'ps-burn',
        ),
      ).called(1);
    });

    test('内嵌图像字幕（embed+pgs）由内建选择，不出 URL', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              streams: [
                videoStream(),
                subtitleStream(
                  index: 6,
                  codec: 'pgs',
                  isTextSubtitleStream: false,
                  deliveryMethod: 'Embed',
                ),
              ],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.subtitleStreams.single.deliveryUrl, isNull);
    });

    test('多 source 字幕合并：选中 source 在前，其余补充且去重', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              id: 'src-a',
              streams: [
                subtitleStream(index: 2, title: 'English'),
                subtitleStream(index: 3, title: 'Duplicate'),
              ],
            ),
            mediaSource(
              id: 'src-b',
              streams: [
                subtitleStream(index: 3, title: 'Duplicate'),
                subtitleStream(index: 4, title: 'Japanese'),
              ],
            ),
          ],
        ),
      );
      when(() => api.getMediaItemDetail(any())).thenAnswer(
        (_) async => EmbyMediaItemDto(id: 'item-1', name: 'Inception'),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      // 选中 source（src-a）在前；src-b 的 Duplicate 被去重，Japanese 补充。
      expect(
        plan.subtitleStreams.map((s) => s.title).toList(),
        ['English', 'Duplicate', 'Japanese'],
      );
    });

    test('详情接口补充的字幕并入结果', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(streams: [subtitleStream(index: 2, title: 'English')]),
          ],
        ),
      );
      when(() => api.getMediaItemDetail(any())).thenAnswer(
        (_) async => EmbyMediaItemDto(
          id: 'item-1',
          name: 'Inception',
          mediaSources: [
            EmbyMediaSourceDto.fromJson(
              mediaSource(
                id: 'detail-src',
                streams: [subtitleStream(index: 9, title: 'FromDetail')],
              ),
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(
        plan.subtitleStreams.map((s) => s.title).toList(),
        ['English', 'FromDetail'],
      );
    });
  });

  group('音轨标题', () {
    test('自定义标题优先，title 与 displayTitle 不同用 | 拼接', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              streams: [
                audioStream(
                  index: 1,
                  title: 'Commentary',
                  displayTitle: '导演评论音轨',
                ),
              ],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.audioStreams.single.title, 'Commentary | 导演评论音轨');
    });

    test('无标题时按 语言 编码 声道 拼装', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              streams: [
                audioStream(
                  index: 2,
                  language: 'eng',
                  codec: 'aac',
                  channels: 6,
                  bitrate: 384000,
                ),
              ],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.audioStreams.single.title, 'eng AAC 6ch · 5.1 环绕声 @384kbps');
      expect(plan.audioStreams.single.language, 'eng');
    });

    test('全空元数据回退 音轨 N', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              streams: [
                audioStream(
                  index: 7,
                  title: null,
                  language: null,
                  codec: null,
                  channels: null,
                  bitrate: null,
                ),
              ],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.audioStreams.single.title, '音轨 7');
    });

    test('选中 source 无音轨时从全部 source 补齐', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(id: 'src-a', streams: [videoStream()]),
            mediaSource(
              id: 'src-b',
              streams: [audioStream(index: 1, title: 'Rescue')],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.audioStreams.single.title, 'Rescue');
    });
  });

  group('章节与标记', () {
    test('章节 ticks 转 Duration，标记仅保留 intro/outro', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              streams: [videoStream()],
              chapters: [
                {'Name': 'Opening', 'StartPositionTicks': 10000000},
                {'Name': 'Ending', 'StartPositionTicks': 30000000},
              ],
              markers: [
                {
                  'MarkerType': 'Intro',
                  'StartPositionTicks': 0,
                  'EndPositionTicks': 5000000,
                },
                {
                  'MarkerType': 'Credits',
                  'StartPositionTicks': 90000000,
                  'EndPositionTicks': 95000000,
                },
              ],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.chapters, hasLength(2));
      expect(plan.chapters.first.title, 'Opening');
      expect(plan.chapters.first.startTime, const Duration(seconds: 1));
      expect(plan.markers.keys, ['intro']);
      expect(plan.markers['intro']!.start, Duration.zero);
      expect(plan.markers['intro']!.end, const Duration(milliseconds: 500));
    });
  });

  group('视频信息', () {
    test('转码查询参数 MaxWidth 优先于流元数据', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [
            mediaSource(
              bitrate: 20000000,
              transcodingUrl:
                  '/emby/videos/hls/master.m3u8?MaxWidth=1280&MaxHeight=720&VideoBitrate=4000000',
              streams: [videoStream(width: 3840, height: 2160, bitrate: 20000000)],
            ),
          ],
        ),
      );

      final plan = await repository.getPlaybackPlan(
        buildItem(),
        maxStreamingBitrate: 5000000,
      );

      expect(plan.videoInfo, isNotNull);
      expect(plan.videoInfo!.width, 1280);
      expect(plan.videoInfo!.height, 720);
      expect(plan.videoInfo!.bitrate, 4000000);
      expect(plan.videoInfo!.sourceWidth, 3840);
      expect(plan.videoInfo!.sourceHeight, 2160);
      expect(plan.videoInfo!.isTranscoding, isTrue);
    });

    test('无视频流时 videoInfo 为空', () async {
      stubPlaybackInfo(
        () => playbackInfo(
          sources: [mediaSource(streams: [audioStream()])],
        ),
      );

      final plan = await repository.getPlaybackPlan(buildItem());

      expect(plan.videoInfo, isNull);
    });
  });

  group('缓存与并发合并', () {
    test('相同参数重复请求命中缓存，仅一次网络调用', () async {
      var calls = 0;
      when(
        () => api.getPlaybackInfo(
          itemId: any(named: 'itemId'),
          maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
          requireAvc: any(named: 'requireAvc'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          mediaSourceId: any(named: 'mediaSourceId'),
          playSessionId: any(named: 'playSessionId'),
          deviceProfile: any(named: 'deviceProfile'),
          preferTranscoding: any(named: 'preferTranscoding'),
        ),
      ).thenAnswer((_) async {
        calls++;
        return playbackInfo(
          sources: [mediaSource(streams: [videoStream()])],
        );
      });

      final plan1 = await repository.getPlaybackPlan(buildItem());
      final plan2 = await repository.getPlaybackPlan(buildItem());

      expect(calls, 1);
      expect(plan1.url, plan2.url);
    });

    test('并发相同参数合并为一次 in-flight 请求', () async {
      final gate = Completer<void>();
      var calls = 0;
      when(
        () => api.getPlaybackInfo(
          itemId: any(named: 'itemId'),
          maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
          requireAvc: any(named: 'requireAvc'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          mediaSourceId: any(named: 'mediaSourceId'),
          playSessionId: any(named: 'playSessionId'),
          deviceProfile: any(named: 'deviceProfile'),
          preferTranscoding: any(named: 'preferTranscoding'),
        ),
      ).thenAnswer((_) async {
        calls++;
        await gate.future;
        return playbackInfo(
          sources: [mediaSource(streams: [videoStream()])],
        );
      });

      final f1 = repository.getPlaybackPlan(buildItem());
      final f2 = repository.getPlaybackPlan(buildItem());
      final f3 = repository.getPlaybackPlan(buildItem());
      await pumpEventQueue();
      gate.complete();
      final plans = await Future.wait([f1, f2, f3]);

      expect(calls, 1);
      expect(plans[0].url, plans[1].url);
      expect(plans[1].url, plans[2].url);
    });

    test('不同轨道选择参数不共享缓存', () async {
      var calls = 0;
      when(
        () => api.getPlaybackInfo(
          itemId: any(named: 'itemId'),
          maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
          requireAvc: any(named: 'requireAvc'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          mediaSourceId: any(named: 'mediaSourceId'),
          playSessionId: any(named: 'playSessionId'),
          deviceProfile: any(named: 'deviceProfile'),
          preferTranscoding: any(named: 'preferTranscoding'),
        ),
      ).thenAnswer((_) async {
        calls++;
        return playbackInfo(
          sources: [mediaSource(streams: [videoStream()])],
        );
      });

      await repository.getPlaybackPlan(buildItem(), audioStreamIndex: 1);
      await repository.getPlaybackPlan(buildItem(), audioStreamIndex: 2);

      expect(calls, 2);
    });

    test('负数索引归一化后与 null 共享缓存', () async {
      var calls = 0;
      when(
        () => api.getPlaybackInfo(
          itemId: any(named: 'itemId'),
          maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
          requireAvc: any(named: 'requireAvc'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          mediaSourceId: any(named: 'mediaSourceId'),
          playSessionId: any(named: 'playSessionId'),
          deviceProfile: any(named: 'deviceProfile'),
          preferTranscoding: any(named: 'preferTranscoding'),
        ),
      ).thenAnswer((_) async {
        calls++;
        return playbackInfo(
          sources: [mediaSource(streams: [videoStream()])],
        );
      });

      await repository.getPlaybackPlan(buildItem(), subtitleStreamIndex: -1);
      await repository.getPlaybackPlan(buildItem());

      expect(calls, 1);
    });

    test('clearPlaybackPlanCache 后强制重新请求', () async {
      var calls = 0;
      when(
        () => api.getPlaybackInfo(
          itemId: any(named: 'itemId'),
          maxStreamingBitrate: any(named: 'maxStreamingBitrate'),
          requireAvc: any(named: 'requireAvc'),
          audioStreamIndex: any(named: 'audioStreamIndex'),
          subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
          mediaSourceId: any(named: 'mediaSourceId'),
          playSessionId: any(named: 'playSessionId'),
          deviceProfile: any(named: 'deviceProfile'),
          preferTranscoding: any(named: 'preferTranscoding'),
        ),
      ).thenAnswer((_) async {
        calls++;
        return playbackInfo(
          sources: [mediaSource(streams: [videoStream()])],
        );
      });

      await repository.getPlaybackPlan(buildItem());
      EmbyPlaybackRepositoryImpl.clearPlaybackPlanCache();
      await repository.getPlaybackPlan(buildItem());

      expect(calls, 2);
    });
  });
}
