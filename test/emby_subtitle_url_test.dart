import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowhub/core/services/security_service.dart';
import 'package:meowhub/core/session/session_expired_notifier.dart';
import 'package:meowhub/data/datasources/emby_api_client.dart';
import 'package:meowhub/domain/entities/media_service_config.dart';
import 'package:mocktail/mocktail.dart';

class MockSecurityService extends Mock implements SecurityService {}

void main() {
  late MockSecurityService security;

  final config = MediaServiceConfig(
    type: MediaServiceType.emby,
    serverUrl: 'https://demo.local/',
    username: 'alice',
    password: 'secret',
    deviceId: 'device-1',
  );

  EmbyApiClient buildClient() {
    return EmbyApiClient(
      config: config,
      securityService: security,
      sessionExpiredNotifier: SessionExpiredNotifier(),
      dio: Dio(),
    );
  }

  setUp(() {
    security = MockSecurityService();
    when(
      () => security.readAccessToken(namespace: any(named: 'namespace')),
    ).thenAnswer((_) async => 'token-abc');
  });

  group('buildSubtitleStreamUrl - codec 映射', () {
    test('subrip 映射为 srt', () async {
      final url = await buildClient().buildSubtitleStreamUrl(
        itemId: 'item1',
        streamIndex: 2,
        mediaSourceId: 'src1',
        codec: 'subrip',
      );
      expect(url, contains('/Subtitles/2/0/Stream.srt'));
    });

    test('webvtt 映射为 vtt', () async {
      final url = await buildClient().buildSubtitleStreamUrl(
        itemId: 'item1',
        streamIndex: 0,
        mediaSourceId: 'src1',
        codec: 'WebVTT',
      );
      expect(url, contains('/Subtitles/0/0/Stream.vtt'));
    });

    test('pgs/pgssub 映射为 sup', () async {
      final client = buildClient();
      for (final codec in ['pgs', 'PGSSUB']) {
        final url = await client.buildSubtitleStreamUrl(
          itemId: 'item1',
          streamIndex: 1,
          mediaSourceId: 'src1',
          codec: codec,
        );
        expect(url, contains('/Subtitles/1/0/Stream.sup'), reason: codec);
      }
    });

    test('其他非空 codec 原样保留（小写化）', () async {
      final url = await buildClient().buildSubtitleStreamUrl(
        itemId: 'item1',
        streamIndex: 0,
        mediaSourceId: 'src1',
        codec: 'ASS',
      );
      expect(url, contains('Stream.ass'));
    });

    test('空 codec 与 null codec 均回退 vtt', () async {
      final client = buildClient();
      for (final codec in [null, '', '  ']) {
        final url = await client.buildSubtitleStreamUrl(
          itemId: 'item1',
          streamIndex: 0,
          mediaSourceId: 'src1',
          codec: codec,
        );
        expect(Uri.parse(url!).path, endsWith('Stream.vtt'), reason: '$codec');
      }
    });

    test('buildSubtitleVttUrl 默认 vtt', () async {
      final url = await buildClient().buildSubtitleVttUrl(
        itemId: 'item1',
        streamIndex: 3,
        mediaSourceId: 'src1',
      );
      expect(url, contains('/emby/Videos/item1/src1/Subtitles/3/0/Stream.vtt'));
    });
  });

  group('buildSubtitleStreamUrl - mediaSourceId 路径', () {
    test('拼接 api_key 与 PlaySessionId', () async {
      final url = await buildClient().buildSubtitleStreamUrl(
        itemId: 'item1',
        streamIndex: 2,
        mediaSourceId: 'src1',
        codec: 'subrip',
        playSessionId: 'ps-1',
      );
      final uri = Uri.parse(url!);
      expect(uri.path, '/emby/Videos/item1/src1/Subtitles/2/0/Stream.srt');
      expect(uri.queryParameters['api_key'], 'token-abc');
      expect(uri.queryParameters['PlaySessionId'], 'ps-1');
    });

    test('无 token 时不带 api_key', () async {
      when(
        () => security.readAccessToken(namespace: any(named: 'namespace')),
      ).thenAnswer((_) async => null);

      final url = await buildClient().buildSubtitleStreamUrl(
        itemId: 'item1',
        streamIndex: 0,
        mediaSourceId: 'src1',
      );
      final uri = Uri.parse(url!);
      expect(uri.queryParameters.containsKey('api_key'), isFalse);
    });
  });

  group('buildSubtitleStreamUrl - deliveryUrl 重写', () {
    test('无 mediaSourceId 且无 deliveryUrl 时返回 null', () async {
      final client = buildClient();
      expect(
        await client.buildSubtitleStreamUrl(itemId: 'item1', streamIndex: 0),
        isNull,
      );
      expect(
        await client.buildSubtitleStreamUrl(
          itemId: 'item1',
          streamIndex: 0,
          deliveryUrl: '   ',
        ),
        isNull,
      );
    });

    test('相对 deliveryUrl 拼到 serverUrl 并重写扩展名', () async {
      final url = await buildClient().buildSubtitleStreamUrl(
        itemId: 'item1',
        streamIndex: 0,
        deliveryUrl: '/emby/Videos/item1/src1/Subtitles/3/0/Stream.vtt',
        codec: 'subrip',
      );
      final uri = Uri.parse(url!);
      expect(
        uri.toString(),
        'https://demo.local/emby/Videos/item1/src1/Subtitles/3/0/Stream.srt?api_key=token-abc',
      );
    });

    test('绝对 deliveryUrl 保留原始 host，不覆盖已有 api_key', () async {
      final url = await buildClient().buildSubtitleStreamUrl(
        itemId: 'item1',
        streamIndex: 0,
        deliveryUrl: 'https://cdn.other/subtitles/Stream.vtt?api_key=orig',
        codec: 'subrip',
      );
      final uri = Uri.parse(url!);
      expect(uri.host, 'cdn.other');
      expect(uri.queryParameters['api_key'], 'orig');
    });

    test('deliveryUrl 无 Stream 段时在路径尾部追加扩展名', () async {
      final url = await buildClient().buildSubtitleStreamUrl(
        itemId: 'item1',
        streamIndex: 0,
        deliveryUrl: '/emby/Videos/item1/Download',
        codec: 'subrip',
      );
      final uri = Uri.parse(url!);
      expect(uri.path, '/emby/Videos/item1/Download.srt');
    });

    test('合并缺失的 PlaySessionId', () async {
      final url = await buildClient().buildSubtitleStreamUrl(
        itemId: 'item1',
        streamIndex: 0,
        deliveryUrl: '/emby/Subtitles/3/0/Stream.vtt',
        playSessionId: 'ps-9',
      );
      final uri = Uri.parse(url!);
      expect(uri.queryParameters['PlaySessionId'], 'ps-9');
    });

    test('deliveryUrl 优先级低于 mediaSourceId', () async {
      final url = await buildClient().buildSubtitleStreamUrl(
        itemId: 'item1',
        streamIndex: 0,
        mediaSourceId: 'src1',
        deliveryUrl: '/emby/Subtitles/3/0/Stream.vtt',
      );
      final uri = Uri.parse(url!);
      expect(uri.path, contains('/Videos/item1/src1/'));
    });
  });
}
