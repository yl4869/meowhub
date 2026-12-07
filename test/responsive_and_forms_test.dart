import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowhub/domain/entities/media_service_config.dart';
import 'package:meowhub/providers/app_provider.dart';
import 'package:meowhub/theme/app_theme.dart';
import 'package:meowhub/ui/file_source/file_source_tile.dart';
import 'package:meowhub/ui/file_source/file_source_type_selector.dart';
import 'package:meowhub/ui/responsive/responsive_layout_builder.dart';

Widget wrap(Widget child) {
  return MaterialApp(
    theme: AppTheme.dark(),
    home: Scaffold(body: child),
  );
}

/// 真实调整测试视口大小，使布局约束与 MediaQuery 一致。
Future<void> setViewSize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  group('AppResponsiveBreakpoints', () {
    test('平板断点 720：边界值语义', () {
      expect(AppResponsiveBreakpoints.isTabletShortestSide(719.9), isFalse);
      expect(AppResponsiveBreakpoints.isTabletShortestSide(720), isTrue);
      expect(AppResponsiveBreakpoints.isTabletShortestSide(1024), isTrue);
      expect(AppResponsiveBreakpoints.isTabletShortestSide(360), isFalse);
    });
  });

  group('ResponsiveLayoutBuilder', () {
    testWidgets('手机尺寸仅构建 mobile 子树', (tester) async {
      await setViewSize(tester, const Size(400, 800));
      var mobileBuilt = 0;
      var tabletBuilt = 0;

      await tester.pumpWidget(
        wrap(
          ResponsiveLayoutBuilder(
            mobileBuilder: (context, maxWidth) {
              mobileBuilt++;
              return Text('mobile-${maxWidth.toInt()}');
            },
            tabletBuilder: (context, maxWidth) {
              tabletBuilt++;
              return Text('tablet-${maxWidth.toInt()}');
            },
          ),
        ),
      );

      expect(find.text('mobile-400'), findsOneWidget);
      expect(find.byKey(const ValueKey('responsive-mobile')), findsOneWidget);
      expect(find.byKey(const ValueKey('responsive-tablet')), findsNothing);
      expect(mobileBuilt, 1);
      expect(tabletBuilt, 0); // 另一布局不实例化
    });

    testWidgets('平板尺寸仅构建 tablet 子树', (tester) async {
      await setViewSize(tester, const Size(900, 1200));
      var mobileBuilt = 0;

      await tester.pumpWidget(
        wrap(
          ResponsiveLayoutBuilder(
            mobileBuilder: (context, maxWidth) {
              mobileBuilt++;
              return const Text('mobile');
            },
            tabletBuilder: (context, maxWidth) =>
                Text('tablet-${maxWidth.toInt()}'),
          ),
        ),
      );

      expect(find.text('tablet-900'), findsOneWidget);
      expect(find.byKey(const ValueKey('responsive-tablet')), findsOneWidget);
      expect(find.text('mobile'), findsNothing);
      expect(mobileBuilt, 0);
    });

    testWidgets('尺寸切换时重建为对应布局', (tester) async {
      Widget build() => wrap(
        ResponsiveLayoutBuilder(
          mobileBuilder: (context, maxWidth) => const Text('mobile'),
          tabletBuilder: (context, maxWidth) => const Text('tablet'),
        ),
      );

      await setViewSize(tester, const Size(400, 800));
      await tester.pumpWidget(build());
      expect(find.text('mobile'), findsOneWidget);

      tester.view.physicalSize = const Size(1000, 800);
      await tester.pumpWidget(build());
      expect(find.text('tablet'), findsOneWidget);
      expect(find.text('mobile'), findsNothing);
    });

    testWidgets('自定义 builder 接收布局上下文', (tester) async {
      await setViewSize(tester, const Size(360, 720));
      ResponsiveLayoutContext? received;

      await tester.pumpWidget(
        wrap(
          ResponsiveLayoutBuilder(
            mobileBuilder: (context, maxWidth) => const SizedBox(),
            tabletBuilder: (context, maxWidth) => const SizedBox(),
            builder: (context, layout) {
              received = layout;
              return Text(
                layout.isTablet ? 'ctx-tablet' : 'ctx-mobile',
              );
            },
          ),
        ),
      );

      expect(find.text('ctx-mobile'), findsOneWidget);
      expect(received, isNotNull);
      expect(received!.isMobile, isTrue);
      expect(received!.isTablet, isFalse);
      expect(received!.layoutType, ResponsiveLayoutType.mobile);
      expect(received!.maxWidth, 360);
    });
  });

  group('FileSourceTypeSelector', () {
    testWidgets('当前仅开放 Emby 入口（Plex/Jellyfin/本地为待开发功能）',
        (tester) async {
      await tester.pumpWidget(
        wrap(FileSourceTypeSelector(onSelected: (_) {})),
      );

      expect(find.text('Emby'), findsOneWidget);
      // TODO(新功能): 开放 Plex/Jellyfin/本地源后改为 findsOneWidget。
      expect(find.text('Plex'), findsNothing);
      expect(find.text('Jellyfin'), findsNothing);
      expect(find.text('本地视频'), findsNothing);
    });

    testWidgets('点击卡片回调对应类型', (tester) async {
      final selected = <MediaServiceType>[];
      await tester.pumpWidget(
        wrap(FileSourceTypeSelector(onSelected: selected.add)),
      );

      await tester.tap(find.text('Emby'));

      expect(selected, [MediaServiceType.emby]);
    });
  });

  group('FileSourceTile', () {
    MediaServerInfo server({bool placeholder = false}) {
      return MediaServerInfo(
        id: placeholder ? 'empty-source' : 'emby:https://demo.local:alice',
        name: placeholder ? '未添加文件源' : '家庭影院',
        baseUrl: placeholder ? '' : 'https://demo.local',
        type: MediaServiceType.emby,
      );
    }

    testWidgets('渲染名称，点击触发 onTap', (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        wrap(
          FileSourceTile(
            server: server(),
            isSelected: false,
            onTap: () => tapped++,
          ),
        ),
      );

      expect(find.text('家庭影院'), findsOneWidget);
      expect(find.byIcon(Icons.dns_rounded), findsOneWidget);

      await tester.tap(find.text('家庭影院'));
      expect(tapped, 1);
    });

    testWidgets('选中态展示选中图标', (tester) async {
      await tester.pumpWidget(
        wrap(
          FileSourceTile(
            server: server(),
            isSelected: true,
            onTap: () {},
          ),
        ),
      );

      expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
    });

    testWidgets('编辑按钮：普通源显示、占位源隐藏', (tester) async {
      var edited = 0;
      await tester.pumpWidget(
        wrap(
          FileSourceTile(
            server: server(),
            isSelected: false,
            onTap: () {},
            onEdit: () => edited++,
          ),
        ),
      );

      await tester.tap(find.byType(IconButton));
      expect(edited, 1);

      await tester.pumpWidget(
        wrap(
          FileSourceTile(
            server: server(placeholder: true),
            isSelected: false,
            onTap: () {},
            onEdit: () => edited++,
          ),
        ),
      );
      expect(find.byType(IconButton), findsNothing);
    });
  });
}
