import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:meowhub/core/persistence/file_source_store.dart';
import 'package:meowhub/core/services/capability_prober.dart';
import 'package:meowhub/core/services/security_service.dart';
import 'package:meowhub/core/session/session_expired_notifier.dart';
import 'package:meowhub/data/datasources/local_media_database.dart';
import 'package:meowhub/data/datasources/local_watch_history_data_source.dart';
import 'package:meowhub/data/repositories/media_service_manager_impl.dart';
import 'package:meowhub/main.dart';

void main() {
  testWidgets('无配置启动：完整装配并渲染首页空态', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      MeowHubApp(
        preferences: preferences,
        capabilityProber: CapabilityProber(),
        securityService: SecurityService(preferences: preferences),
        mediaServiceManager: MediaServiceManagerImpl(preferences: preferences),
        fileSourceStore: FileSourceStore(),
        initialServers: const [],
        initialSelectedServerId: null,
        sessionExpiredNotifier: SessionExpiredNotifier(),
        localWatchHistoryDataSource: InMemoryLocalWatchHistoryDataSource(),
        localMediaDatabase: LocalMediaDatabase(),
      ),
    );
    // 首页加载为异步流程，避免使用 pumpAndSettle（骨架屏动画可能永不静止）。
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('未添加文件源'), findsWidgets);
  });
}
