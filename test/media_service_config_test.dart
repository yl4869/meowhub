import 'package:flutter_test/flutter_test.dart';

import 'package:meowhub/data/mappers/media_service_config_serializer.dart';
import 'package:meowhub/domain/entities/media_service_config.dart';

/// MediaServiceConfig 校验/规范化 + 序列化往返测试。
void main() {
  group('isValid', () {
    test('Emby 需要 serverUrl + 用户名 + 密码', () {
      const base = MediaServiceConfig(
        type: MediaServiceType.emby,
        serverUrl: 'http://192.168.1.2:8096',
      );
      expect(base.isValid, isFalse);
      expect(
        base.copyWith(username: 'u', password: 'p').isValid,
        isTrue,
      );
    });

    test('Emby 用户名/密码仅空白时无效', () {
      const config = MediaServiceConfig(
        type: MediaServiceType.emby,
        serverUrl: 'http://s:8096',
        username: '   ',
        password: '  ',
      );
      expect(config.isValid, isFalse);
    });

    test('Emby 空 serverUrl 无效', () {
      const config = MediaServiceConfig(
        type: MediaServiceType.emby,
        serverUrl: '',
        username: 'u',
        password: 'p',
      );
      expect(config.isValid, isFalse);
    });

    test('Plex/Jellyfin 只需要 serverUrl', () {
      for (final type in [MediaServiceType.plex, MediaServiceType.jellyfin]) {
        expect(
          MediaServiceConfig(type: type, serverUrl: 'http://x').isValid,
          isTrue,
        );
        expect(
          MediaServiceConfig(type: type, serverUrl: '').isValid,
          isFalse,
        );
      }
    });

    test('Local 需要非空 localPaths 且全部非空白', () {
      const empty = MediaServiceConfig(
        type: MediaServiceType.local,
        serverUrl: '',
      );
      expect(empty.isValid, isFalse);

      const blankPath = MediaServiceConfig(
        type: MediaServiceType.local,
        serverUrl: '',
        localPaths: ['  '],
      );
      expect(blankPath.isValid, isFalse);

      const ok = MediaServiceConfig(
        type: MediaServiceType.local,
        serverUrl: '',
        localPaths: ['/sdcard/Movies', '/sdcard/TV'],
      );
      expect(ok.isValid, isTrue);
    });
  });

  group('normalizedServerUrl', () {
    test('去除末尾斜杠', () {
      const config = MediaServiceConfig(
        type: MediaServiceType.emby,
        serverUrl: 'http://192.168.1.2:8096/',
      );
      expect(config.normalizedServerUrl, 'http://192.168.1.2:8096');
    });

    test('无末尾斜杠保持不变', () {
      const config = MediaServiceConfig(
        type: MediaServiceType.emby,
        serverUrl: 'http://192.168.1.2:8096',
      );
      expect(config.normalizedServerUrl, 'http://192.168.1.2:8096');
    });
  });

  group('credentialNamespace', () {
    test('服务器与用户名大小写归一', () {
      const a = MediaServiceConfig(
        type: MediaServiceType.emby,
        serverUrl: 'http://Server:8096/',
        username: ' Admin ',
      );
      const b = MediaServiceConfig(
        type: MediaServiceType.emby,
        serverUrl: 'http://server:8096',
        username: 'admin',
      );
      expect(a.credentialNamespace, b.credentialNamespace);
    });

    test('本地源按路径排序生成命名空间', () {
      const a = MediaServiceConfig(
        type: MediaServiceType.local,
        serverUrl: '',
        localPaths: ['/b', '/a'],
      );
      const b = MediaServiceConfig(
        type: MediaServiceType.local,
        serverUrl: '',
        localPaths: ['/a', '/b'],
      );
      expect(a.credentialNamespace, 'local:/a|/b');
      expect(a.credentialNamespace, b.credentialNamespace);
    });
  });

  group('MediaServiceConfigSerializer', () {
    test('默认不序列化密码', () {
      const config = MediaServiceConfig(
        type: MediaServiceType.emby,
        serverUrl: 'http://s:8096/',
        username: 'u',
        password: 'secret',
      );
      final json = MediaServiceConfigSerializer.toJson(config);
      expect(json.containsKey('password'), isFalse);
      expect(json['serverUrl'], 'http://s:8096');
    });

    test('includePassword 时包含密码', () {
      const config = MediaServiceConfig(
        type: MediaServiceType.emby,
        serverUrl: 'http://s:8096',
        username: 'u',
        password: 'secret',
      );
      final json = MediaServiceConfigSerializer.toJson(
        config,
        includePassword: true,
      );
      expect(json['password'], 'secret');
    });

    test('序列化-反序列化往返保持字段', () {
      const config = MediaServiceConfig(
        type: MediaServiceType.jellyfin,
        serverUrl: 'http://j:8096',
        username: 'u',
        deviceId: 'dev-1',
        localPaths: ['/a', '/b'],
      );
      final restored = MediaServiceConfigSerializer.fromJson(
        MediaServiceConfigSerializer.toJson(config, includePassword: true),
      );
      expect(restored.type, config.type);
      expect(restored.serverUrl, config.serverUrl);
      expect(restored.username, config.username);
      expect(restored.deviceId, config.deviceId);
      expect(restored.localPaths, config.localPaths);
    });

    test('未知 type 回退到 emby', () {
      final restored = MediaServiceConfigSerializer.fromJson({
        'type': 'unknown_service',
        'serverUrl': 'http://x',
      });
      expect(restored.type, MediaServiceType.emby);
    });

    test('缺失字段安全降级', () {
      final restored = MediaServiceConfigSerializer.fromJson(const {});
      expect(restored.serverUrl, '');
      expect(restored.localPaths, isEmpty);
    });
  });
}
