import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowhub/core/services/security_service.dart';
import 'package:meowhub/core/session/session_expired_notifier.dart';
import 'package:meowhub/data/network/emby_auth_interceptor.dart';
import 'package:mocktail/mocktail.dart';

class MockSecurityService extends Mock implements SecurityService {}

/// 记录请求并按 handler 返回响应的假适配器。
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Object body, {int status = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  late MockSecurityService security;
  late SessionExpiredNotifier notifier;
  late _RecordingAdapter adapter;
  late Dio dio;

  const namespace = 'emby:https://demo.local:alice';
  const deviceId = 'device-42';

  Dio buildDio() {
    final d = Dio(BaseOptions(baseUrl: 'https://demo.local'))
      ..httpClientAdapter = adapter;
    d.interceptors.add(
      EmbyAuthInterceptor(
        securityService: security,
        sessionExpiredNotifier: notifier,
        namespace: namespace,
        deviceId: deviceId,
      ),
    );
    return d;
  }

  setUp(() {
    security = MockSecurityService();
    notifier = SessionExpiredNotifier();
    adapter = _RecordingAdapter((options) async => _jsonBody({'ok': true}));
    dio = buildDio();
    when(
      () => security.clearAuthSession(namespace: any(named: 'namespace')),
    ).thenAnswer((_) async {});
    when(
      () => security.readAccessToken(namespace: any(named: 'namespace')),
    ).thenAnswer((_) async => null);
  });

  group('EmbyAuthInterceptor.onRequest - 请求头注入', () {
    test('注入 X-Emby-Authorization 与 X-Emby-Device-Id', () async {
      await dio.get('/emby/Items');

      final options = adapter.requests.single;
      expect(options.headers['X-Emby-Device-Id'], deviceId);
      final auth = options.headers['X-Emby-Authorization'] as String;
      expect(auth, contains('MediaBrowser'));
      expect(auth, contains('Client="MeowHub"'));
      expect(auth, contains('DeviceId="$deviceId"'));
    });

    test('有 token 时注入 X-Emby-Token', () async {
      when(
        () => security.readAccessToken(namespace: namespace),
      ).thenAnswer((_) async => 'token-abc');

      await dio.get('/emby/Items');

      expect(adapter.requests.single.headers['X-Emby-Token'], 'token-abc');
    });

    test('无 token 时不注入 X-Emby-Token', () async {
      await dio.get('/emby/Items');

      expect(adapter.requests.single.headers.containsKey('X-Emby-Token'), isFalse);
    });

    test('token 为空字符串时不注入 X-Emby-Token', () async {
      when(
        () => security.readAccessToken(namespace: namespace),
      ).thenAnswer((_) async => '');

      await dio.get('/emby/Items');

      expect(adapter.requests.single.headers.containsKey('X-Emby-Token'), isFalse);
    });

    test('withToken=false 时跳过 token 读取，仍注入 Emby 标识头', () async {
      await dio.get('/emby/Users/AuthenticateByName', queryParameters: {
        'x': 1,
      }, options: Options(extra: {'withToken': false}));

      final options = adapter.requests.single;
      expect(options.headers['X-Emby-Device-Id'], deviceId);
      expect(options.headers.containsKey('X-Emby-Token'), isFalse);
      verifyNever(() => security.readAccessToken(namespace: any(named: 'namespace')));
    });

    test('读取 token 抛异常时请求被拒绝为 DioException', () async {
      when(
        () => security.readAccessToken(namespace: namespace),
      ).thenThrow(StateError('storage broken'));

      await expectLater(
        dio.get('/emby/Items'),
        throwsA(
          isA<DioException>().having(
            (e) => e.error,
            'error',
            isA<StateError>(),
          ),
        ),
      );
      expect(adapter.requests, isEmpty);
    });
  });

  group('EmbyAuthInterceptor.onError - 401 会话失效', () {
    test('401 时清理登录态并通知会话失效', () async {
      adapter = _RecordingAdapter(
        (options) async => _jsonBody({'message': 'unauthorized'}, status: 401),
      );
      dio = buildDio();

      await expectLater(
        dio.get('/emby/Items'),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            401,
          ),
        ),
      );

      verify(
        () => security.clearAuthSession(namespace: namespace),
      ).called(1);
      expect(notifier.requiresLogin, isTrue);
    });

    test('401 通知幂等：重复 401 只置一次状态', () async {
      adapter = _RecordingAdapter(
        (options) async => _jsonBody({}, status: 401),
      );
      dio = buildDio();

      var notifyCount = 0;
      notifier.addListener(() => notifyCount++);

      await expectLater(
        dio.get('/emby/Items'),
        throwsA(isA<DioException>()),
      );
      await expectLater(
        dio.get('/emby/Items'),
        throwsA(isA<DioException>()),
      );

      expect(notifier.requiresLogin, isTrue);
      expect(notifyCount, 1);
    });

    test('非 401 错误不清理登录态、不通知', () async {
      adapter = _RecordingAdapter(
        (options) async => _jsonBody({}, status: 500),
      );
      dio = buildDio();

      await expectLater(
        dio.get('/emby/Items'),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            500,
          ),
        ),
      );

      verifyNever(() => security.clearAuthSession(namespace: any(named: 'namespace')));
      expect(notifier.requiresLogin, isFalse);
    });

    test('markAuthenticated 可复位会话失效状态', () {
      notifier.notifySessionExpired();
      expect(notifier.requiresLogin, isTrue);

      notifier.markAuthenticated();
      expect(notifier.requiresLogin, isFalse);
    });
  });
}
