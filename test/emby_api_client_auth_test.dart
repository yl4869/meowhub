import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowhub/core/services/security_service.dart';
import 'package:meowhub/core/session/session_expired_notifier.dart';
import 'package:meowhub/data/datasources/emby_api_client.dart';
import 'package:meowhub/domain/entities/media_service_config.dart';
import 'package:mocktail/mocktail.dart';

class MockSecurityService extends Mock implements SecurityService {}

/// 按路径路由的假适配器，支持用 Completer 暂挂响应以制造并发窗口。
class _RoutingAdapter implements HttpClientAdapter {
  _RoutingAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  Iterable<RequestOptions> requestsTo(String path) =>
      requests.where((r) => r.path == path);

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

Map<String, dynamic> authPayload({
  String token = 'token-123',
  String userId = 'user-1',
}) {
  return {
    'User': {'Name': 'alice', 'Id': userId},
    'AccessToken': token,
    'ServerId': 'server-1',
  };
}

void main() {
  late MockSecurityService security;

  final fallbackConfig = MediaServiceConfig(
    type: MediaServiceType.emby,
    serverUrl: 'https://demo.local/',
    username: 'alice',
    password: 'secret',
    deviceId: 'device-1',
  );

  setUp(() {
    security = MockSecurityService();
    when(
      () => security.writeAccessToken(any(), namespace: any(named: 'namespace')),
    ).thenAnswer((_) async {});
    when(
      () => security.writeUserId(any(), namespace: any(named: 'namespace')),
    ).thenAnswer((_) async {});
    when(
      () => security.writePassword(any(), namespace: any(named: 'namespace')),
    ).thenAnswer((_) async {});
    when(
      () => security.readPassword(namespace: any(named: 'namespace')),
    ).thenAnswer((_) async => null);
    when(
      () => security.readAccessToken(namespace: any(named: 'namespace')),
    ).thenAnswer((_) async => null);
    when(
      () => security.readUserId(namespace: any(named: 'namespace')),
    ).thenAnswer((_) async => null);
  });

  EmbyApiClient buildClient({
    required _RoutingAdapter adapter,
    MediaServiceConfig? config,
  }) {
    final dio = Dio(BaseOptions(baseUrl: 'https://demo.local'))
      ..httpClientAdapter = adapter;
    return EmbyApiClient(
      config: config ?? fallbackConfig,
      securityService: security,
      sessionExpiredNotifier: SessionExpiredNotifier(),
      dio: dio,
    );
  }

  group('EmbyApiClient.authenticate - 登录流程', () {
    test('登录成功后持久化 AccessToken/UserId/Password', () async {
      final adapter = _RoutingAdapter(
        (options) async => _jsonBody(authPayload()),
      );
      final client = buildClient(adapter: adapter);

      await client.authenticate();

      final ns = fallbackConfig.credentialNamespace;
      final authRequests = adapter.requestsTo('/emby/Users/AuthenticateByName');
      expect(authRequests, hasLength(1));
      expect(authRequests.single.method, 'POST');
      expect(authRequests.single.extra['withToken'], isFalse);
      expect(authRequests.single.data, {
        'Username': 'alice',
        'Pw': 'secret',
      });
      verify(() => security.writeAccessToken('token-123', namespace: ns)).called(1);
      verify(() => security.writeUserId('user-1', namespace: ns)).called(1);
      verify(() => security.writePassword('secret', namespace: ns)).called(1);
    });

    test('已有可用会话时跳过网络请求', () async {
      final ns = fallbackConfig.credentialNamespace;
      when(() => security.readAccessToken(namespace: ns))
          .thenAnswer((_) async => 'token-abc');
      when(() => security.readUserId(namespace: ns))
          .thenAnswer((_) async => 'user-1');

      final adapter = _RoutingAdapter(
        (options) async => _jsonBody(authPayload()),
      );
      final client = buildClient(adapter: adapter);

      await client.authenticate();

      expect(adapter.requests, isEmpty);
      verifyNever(
        () => security.writeAccessToken(any(), namespace: any(named: 'namespace')),
      );
    });

    test('缺少用户名或密码时抛出异常', () async {
      final config = MediaServiceConfig(
        type: MediaServiceType.emby,
        serverUrl: 'https://demo.local',
        username: '',
        password: null,
        deviceId: 'device-1',
      );
      final adapter = _RoutingAdapter(
        (options) async => _jsonBody(authPayload()),
      );
      final client = buildClient(adapter: adapter, config: config);

      await expectLater(
        client.authenticate(),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('用户名和密码'),
          ),
        ),
      );
      expect(adapter.requests, isEmpty);
    });

    test('存储中的密码优先于配置中的密码', () async {
      final ns = fallbackConfig.credentialNamespace;
      when(() => security.readPassword(namespace: ns))
          .thenAnswer((_) async => 'stored-pw');

      final adapter = _RoutingAdapter(
        (options) async => _jsonBody(authPayload()),
      );
      final client = buildClient(adapter: adapter);

      await client.authenticate();

      expect(adapter.requestsTo('/emby/Users/AuthenticateByName').single.data, {
        'Username': 'alice',
        'Pw': 'stored-pw',
      });
    });

    test('响应缺 AccessToken 时抛出异常', () async {
      final adapter = _RoutingAdapter(
        (options) async => _jsonBody({
          'User': {'Name': 'alice', 'Id': 'user-1'},
          'AccessToken': '',
        }),
      );
      final client = buildClient(adapter: adapter);

      await expectLater(
        client.authenticate(),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('AccessToken'),
          ),
        ),
      );
      verifyNever(
        () => security.writeAccessToken(any(), namespace: any(named: 'namespace')),
      );
    });

    test('登录失败后共享缓存被清除，可重新发起认证', () async {
      var shouldFail = true;
      final adapter = _RoutingAdapter((options) async {
        if (shouldFail) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            response: Response(
              requestOptions: options,
              statusCode: 500,
            ),
          );
        }
        return _jsonBody(authPayload(token: 'token-456'));
      });
      final client = buildClient(
        adapter: adapter,
        config: fallbackConfig.copyWith(username: 'retry-user'),
      );

      await expectLater(client.authenticate(), throwsA(isA<DioException>()));

      shouldFail = false;
      await client.authenticate();

      expect(adapter.requestsTo('/emby/Users/AuthenticateByName'), hasLength(2));
      verify(
        () => security.writeAccessToken(
          'token-456',
          namespace: fallbackConfig.copyWith(username: 'retry-user').credentialNamespace,
        ),
      ).called(1);
    });
  });

  group('EmbyApiClient.authenticate - 并发认证合并', () {
    test('同一命名空间的并发认证只发起一次网络请求', () async {
      final gate = Completer<void>();
      final adapter = _RoutingAdapter((options) async {
        await gate.future;
        return _jsonBody(authPayload());
      });

      // 两个独立客户端实例模拟两个并发请求同时发现登录态失效。
      final client1 = buildClient(adapter: adapter);
      final client2 = buildClient(adapter: adapter);

      final f1 = client1.authenticate();
      final f2 = client2.authenticate();
      // 等两个调用都进入共享 Future 分支后再放行响应。
      await pumpEventQueue();
      gate.complete();
      await Future.wait([f1, f2]);

      expect(adapter.requestsTo('/emby/Users/AuthenticateByName'), hasLength(1));
      verify(
        () => security.writeAccessToken('token-123', namespace: fallbackConfig.credentialNamespace),
      ).called(1);
    });

    test('不同命名空间的并发认证互不影响', () async {
      final gate = Completer<void>();
      final adapter = _RoutingAdapter((options) async {
        await gate.future;
        return _jsonBody(authPayload());
      });

      final configB = fallbackConfig.copyWith(username: 'bob');
      final clientA = buildClient(adapter: adapter);
      final clientB = buildClient(adapter: adapter, config: configB);

      final f1 = clientA.authenticate();
      final f2 = clientB.authenticate();
      await pumpEventQueue();
      gate.complete();
      await Future.wait([f1, f2]);

      expect(adapter.requestsTo('/emby/Users/AuthenticateByName'), hasLength(2));
    });

    test('认证完成后共享缓存清理，下次认证重新走网络', () async {
      final adapter = _RoutingAdapter(
        (options) async => _jsonBody(authPayload(token: 'token-1')),
      );
      final config = fallbackConfig.copyWith(username: 'seq-user');
      final client = buildClient(adapter: adapter, config: config);

      await client.authenticate();
      // 模拟会话再次失效：读取返回空。
      await client.authenticate();

      // 第二次因 _sharedAuthentications 已清理，会重新发起请求。
      //（若第一次后会话仍可用则会跳过——这里两个客户端读取均为空，
      //  所以必须是两次网络请求。）
      expect(adapter.requestsTo('/emby/Users/AuthenticateByName'), hasLength(2));
    });
  });

  group('EmbyApiClient.get - 会话引导', () {
    test('无会话时先自动认证再发起业务请求', () async {
      final ns = fallbackConfig.credentialNamespace;
      // 认证写入后，后续请求可读到 token/userId。
      String? token;
      String? userId;
      when(() => security.writeAccessToken(any(), namespace: ns))
          .thenAnswer((invocation) async {
        token = invocation.positionalArguments.first as String;
      });
      when(() => security.writeUserId(any(), namespace: ns))
          .thenAnswer((invocation) async {
        userId = invocation.positionalArguments.first as String;
      });
      when(() => security.readAccessToken(namespace: ns))
          .thenAnswer((_) async => token);
      when(() => security.readUserId(namespace: ns))
          .thenAnswer((_) async => userId);

      final adapter = _RoutingAdapter((options) async {
        if (options.path == '/emby/Users/AuthenticateByName') {
          return _jsonBody(authPayload());
        }
        return _jsonBody({'Items': []});
      });
      final client = buildClient(adapter: adapter);

      final response = await client.get<Map<String, dynamic>>('/emby/Items');

      expect(response.data, {'Items': []});
      expect(
        adapter.requestsTo('/emby/Users/AuthenticateByName'),
        hasLength(1),
      );
      final biz = adapter.requestsTo('/emby/Items').single;
      expect(biz.headers['X-Emby-Token'], 'token-123');
      expect(biz.headers['X-Emby-Device-Id'], 'device-1');
    });

    test('已有会话时不触发认证', () async {
      final ns = fallbackConfig.credentialNamespace;
      when(() => security.readAccessToken(namespace: ns))
          .thenAnswer((_) async => 'token-abc');
      when(() => security.readUserId(namespace: ns))
          .thenAnswer((_) async => 'user-1');

      final adapter = _RoutingAdapter(
        (options) async => _jsonBody({'Items': []}),
      );
      final client = buildClient(adapter: adapter);

      await client.get<Map<String, dynamic>>('/emby/Items');

      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.path, '/emby/Items');
      expect(adapter.requests.single.headers['X-Emby-Token'], 'token-abc');
    });
  });

  group('MediaServiceConfig 与客户端的约定', () {
    test('normalizedServerUrl 去除尾部斜杠', () {
      expect(fallbackConfig.normalizedServerUrl, 'https://demo.local');
    });

    test('credentialNamespace 由类型+服务器+用户名构成且用户名大小写不敏感', () {
      final lower = fallbackConfig.credentialNamespace;
      final upper = fallbackConfig.copyWith(username: 'ALICE').credentialNamespace;
      expect(lower, 'emby:https://demo.local:alice');
      expect(lower, upper);
    });

    test('client 暴露的 serverUrl/namespace 与配置一致', () {
      final adapter = _RoutingAdapter((options) async => _jsonBody({}));
      final client = buildClient(adapter: adapter);
      expect(client.serverUrl, 'https://demo.local');
      expect(client.securityNamespace, fallbackConfig.credentialNamespace);
    });
  });
}
