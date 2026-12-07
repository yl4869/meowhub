import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowhub/core/persistence/file_source_store.dart';
import 'package:meowhub/domain/entities/media_service_config.dart';
import 'package:meowhub/domain/repositories/i_media_service_manager.dart';
import 'package:meowhub/providers/app_provider.dart';
import 'package:mocktail/mocktail.dart';

class MockMediaServiceManager extends Mock implements IMediaServiceManager {}

class MockFileSourceStore extends Mock implements FileSourceStore {}

MediaServiceConfig embyConfig({String username = 'alice'}) => MediaServiceConfig(
  type: MediaServiceType.emby,
  serverUrl: 'https://demo.local/',
  username: username,
  password: 'secret',
);

void main() {
  late MockMediaServiceManager manager;
  late MockFileSourceStore store;

  setUpAll(() {
    registerFallbackValue(
      const PersistedFileSourceState(sources: [], selectedSourceId: null),
    );
    registerFallbackValue(embyConfig());
  });

  setUp(() {
    manager = MockMediaServiceManager();
    store = MockFileSourceStore();
    when(() => manager.configStream).thenAnswer((_) => const Stream.empty());
    when(() => manager.getSavedConfig()).thenReturn(null);
    when(() => manager.setConfig(any())).thenAnswer((_) async {});
    when(() => manager.clearConfig()).thenAnswer((_) async {});
    when(() => store.save(any())).thenAnswer((_) async {});
    when(() => store.load()).thenAnswer(
      (_) async => const PersistedFileSourceState(
        sources: [],
        selectedSourceId: null,
      ),
    );
  });

  AppProvider buildProvider({
    List<MediaServerInfo> initialServers = const [],
    String? initialSelectedServerId,
  }) {
    return AppProvider(
      mediaServiceManager: manager,
      fileSourceStore: store,
      initialServers: initialServers,
      initialSelectedServerId: initialSelectedServerId,
    );
  }

  group('MediaServerInfo.fromConfig', () {
    test('emby：id 由 类型+URL+用户名 构成，URL 归一化', () {
      final info = MediaServerInfo.fromConfig(config: embyConfig());

      expect(info.id, 'emby:https://demo.local:alice');
      expect(info.baseUrl, 'https://demo.local');
      expect(info.isPlaceholder, isFalse);
    });

    test('命名优先级：自定义名 > host > 类型默认名', () {
      final custom = MediaServerInfo.fromConfig(
        config: embyConfig(),
        name: '  我的影院  ',
      );
      final byHost = MediaServerInfo.fromConfig(config: embyConfig());
      final byType = MediaServerInfo.fromConfig(
        config: MediaServiceConfig(
          type: MediaServiceType.emby,
          serverUrl: 'not a url',
          username: 'a',
          password: 'b',
        ),
      );

      expect(custom.name, '我的影院');
      expect(byHost.name, 'demo.local');
      expect(byType.name, contains('Emby'));
    });

    test('local：id 基于排序后的路径集合，baseUrl 取首个路径', () {
      final config = MediaServiceConfig(
        type: MediaServiceType.local,
        serverUrl: '',
        localPaths: ['/movies', '/shows'],
      );
      final reversed = MediaServiceConfig(
        type: MediaServiceType.local,
        serverUrl: '',
        localPaths: ['/shows', '/movies'],
      );

      final a = MediaServerInfo.fromConfig(config: config);
      final b = MediaServerInfo.fromConfig(config: reversed);

      expect(a.id, b.id); // 与路径顺序无关
      expect(a.baseUrl, '/movies');
      expect(a.name, '本地视频');
    });

    test('占位判定与 toPersistedSource：占位或无配置不持久化', () {
      const placeholder = MediaServerInfo(
        id: 'empty-source',
        name: '未添加文件源',
        baseUrl: '',
        type: MediaServiceType.emby,
      );
      expect(placeholder.isPlaceholder, isTrue);
      expect(placeholder.toPersistedSource, isNull);

      final real = MediaServerInfo.fromConfig(config: embyConfig());
      expect(real.toPersistedSource, isNotNull);
    });
  });

  group('AppProvider 初始状态', () {
    test('无初始服务器：空源占位，未选中', () {
      final provider = buildProvider();
      addTearDown(provider.dispose);

      expect(provider.availableServers, isEmpty);
      expect(provider.hasSelectedServer, isFalse);
      expect(provider.selectedServer.isPlaceholder, isTrue);
      expect(provider.selectedServer.id, 'empty-source');
    });

    test('初始服务器存在但未指定选中：未选择文件源占位', () {
      final server = MediaServerInfo.fromConfig(config: embyConfig());
      final provider = buildProvider(initialServers: [server]);
      addTearDown(provider.dispose);

      expect(provider.availableServers, hasLength(1));
      expect(provider.hasSelectedServer, isFalse);
      expect(provider.selectedServer.id, 'no-source-selected');
    });

    test('初始选中 ID 有效时直接选中', () {
      final server = MediaServerInfo.fromConfig(config: embyConfig());
      final provider = buildProvider(
        initialServers: [server],
        initialSelectedServerId: server.id,
      );
      addTearDown(provider.dispose);

      expect(provider.hasSelectedServer, isTrue);
      expect(provider.selectedServer.id, server.id);
      verify(() => manager.setConfig(any())).called(1);
    });

    test('从 manager 保存的配置构建初始服务器', () {
      when(() => manager.getSavedConfig()).thenReturn(embyConfig());
      final provider = buildProvider();
      addTearDown(provider.dispose);

      expect(provider.availableServers, hasLength(1));
      expect(provider.availableServers.single.baseUrl, 'https://demo.local');
    });
  });

  group('AppProvider 选择与持久化', () {
    test('selectServer 更新选中并持久化', () async {
      final server = MediaServerInfo.fromConfig(config: embyConfig());
      final provider = buildProvider(initialServers: [server]);
      addTearDown(provider.dispose);

      var notified = 0;
      provider.addListener(() => notified++);

      provider.selectServer(server);
      await pumpEventQueue();

      expect(provider.hasSelectedServer, isTrue);
      expect(notified, 1);
      final saved = verify(() => store.save(captureAny())).captured.last
          as PersistedFileSourceState;
      expect(saved.selectedSourceId, server.id);
      expect(saved.sources, hasLength(1));
    });

    test('重复选中同一服务器不重复通知', () {
      final server = MediaServerInfo.fromConfig(config: embyConfig());
      final provider = buildProvider(
        initialServers: [server],
        initialSelectedServerId: server.id,
      );
      addTearDown(provider.dispose);

      var notified = 0;
      provider.addListener(() => notified++);
      provider.selectServer(server);

      expect(notified, 0);
    });

    test('clearSelectedServer 回到未选择状态并持久化 null', () async {
      final server = MediaServerInfo.fromConfig(config: embyConfig());
      final provider = buildProvider(
        initialServers: [server],
        initialSelectedServerId: server.id,
      );
      addTearDown(provider.dispose);

      provider.clearSelectedServer();
      await pumpEventQueue();

      expect(provider.hasSelectedServer, isFalse);
      expect(provider.selectedServer.id, 'no-source-selected');
      final saved = verify(() => store.save(captureAny())).captured.last
          as PersistedFileSourceState;
      expect(saved.selectedSourceId, isNull);
    });
  });

  group('AppProvider.saveConfiguredServer', () {
    test('新增：写入列表并自动选中，激活配置到 manager', () async {
      final provider = buildProvider();
      addTearDown(provider.dispose);

      await provider.saveConfiguredServer(
        customName: '家庭影院',
        config: embyConfig(),
      );

      expect(provider.availableServers, hasLength(1));
      expect(provider.hasSelectedServer, isTrue);
      expect(provider.selectedServer.name, '家庭影院');
      verify(() => manager.setConfig(any())).called(1);
    });

    test('编辑改名换用户：旧条目移除，只保留新条目', () async {
      final old = MediaServerInfo.fromConfig(config: embyConfig(username: 'alice'));
      final provider = buildProvider(
        initialServers: [old],
        initialSelectedServerId: old.id,
      );
      addTearDown(provider.dispose);

      await provider.saveConfiguredServer(
        customName: '新名字',
        config: embyConfig(username: 'bob'),
        editingServerId: old.id,
      );

      expect(provider.availableServers, hasLength(1));
      expect(provider.availableServers.single.id, contains('bob'));
      expect(provider.hasSelectedServer, isTrue);
    });

    test('编辑未选中的服务器不影响当前选中', () async {
      final selected = MediaServerInfo.fromConfig(config: embyConfig(username: 'alice'));
      final other = MediaServerInfo.fromConfig(config: embyConfig(username: 'bob'));
      final provider = buildProvider(
        initialServers: [selected, other],
        initialSelectedServerId: selected.id,
      );
      addTearDown(provider.dispose);

      await provider.saveConfiguredServer(
        customName: 'bob 改名',
        config: embyConfig(username: 'bob'),
        editingServerId: other.id,
      );

      expect(provider.selectedServer.id, selected.id);
      expect(provider.availableServers, hasLength(2));
    });
  });

  group('AppProvider.configStream 外部变更', () {
    test('外部配置变更通知监听器', () async {
      final controller = StreamController<MediaServiceConfig?>();
      addTearDown(controller.close);
      when(() => manager.configStream).thenAnswer((_) => controller.stream);

      final provider = buildProvider();
      addTearDown(provider.dispose);

      var notified = 0;
      provider.addListener(() => notified++);

      controller.add(embyConfig());
      await pumpEventQueue();

      expect(notified, 1);
    });
  });
}
