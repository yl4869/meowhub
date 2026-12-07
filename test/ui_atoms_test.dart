import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowhub/domain/entities/media_item.dart';
import 'package:meowhub/domain/entities/watch_history_item.dart';
import 'package:meowhub/theme/app_theme.dart';
import 'package:meowhub/ui/atoms/expandable_overview_section.dart';
import 'package:meowhub/ui/atoms/info_chip.dart';
import 'package:meowhub/ui/atoms/media_image.dart';
import 'package:meowhub/ui/atoms/playback_error_overlay.dart';
import 'package:meowhub/ui/atoms/poster_card.dart';
import 'package:meowhub/ui/atoms/status_pill.dart';

Widget wrap(Widget child, {double width = 400}) {
  return MaterialApp(
    theme: AppTheme.dark(),
    home: Scaffold(
      body: SingleChildScrollView(
        child: Center(
          child: SizedBox(width: width, child: child),
        ),
      ),
    ),
  );
}

MediaItem item({String? posterUrl, double rating = 7.5}) => MediaItem(
  id: 1,
  title: 'Inception',
  originalTitle: 'Inception',
  type: MediaType.movie,
  sourceType: WatchSourceType.emby,
  sourceId: 'item-1',
  posterUrl: posterUrl,
  rating: rating,
);

void main() {
  group('StatusPill', () {
    testWidgets('渲染标签与数值', (tester) async {
      await tester.pumpWidget(
        wrap(
          const StatusPill(
            icon: Icons.star_rounded,
            label: '评分',
            value: '8.8',
          ),
        ),
      );

      expect(find.text('评分'), findsOneWidget);
      expect(find.text('8.8'), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    });

    testWidgets('trailingIcon 为空时不渲染尾部图标', (tester) async {
      await tester.pumpWidget(
        wrap(
          const StatusPill(
            icon: Icons.star_rounded,
            label: '评分',
            value: '8.8',
          ),
        ),
      );

      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    });

    testWidgets('accent 模式使用强调色', (tester) async {
      await tester.pumpWidget(
        wrap(
          const StatusPill(
            icon: Icons.star_rounded,
            label: '评分',
            value: '8.8',
            accent: true,
          ),
        ),
      );

      final icon = tester.widget<Icon>(find.byIcon(Icons.star_rounded));
      expect(icon.color, AppTheme.accentColor);
    });
  });

  group('InfoChip', () {
    testWidgets('渲染图标与文本', (tester) async {
      await tester.pumpWidget(
        wrap(const InfoChip(icon: Icons.hd_rounded, label: '4K')),
      );

      expect(find.text('4K'), findsOneWidget);
      expect(find.byIcon(Icons.hd_rounded), findsOneWidget);
    });
  });

  group('PlaybackErrorOverlay', () {
    testWidgets('展示错误信息，关闭按钮回调', (tester) async {
      var dismissed = 0;
      await tester.pumpWidget(
        wrap(
          PlaybackErrorOverlay(
            message: '网络连接中断',
            isRetrying: false,
            hasRetry: true,
            onRetry: () {},
            onDismiss: () => dismissed++,
          ),
        ),
      );

      expect(find.text('播放出错'), findsOneWidget);
      expect(find.text('网络连接中断'), findsOneWidget);

      await tester.tap(find.text('关闭'));
      expect(dismissed, 1);
    });

    testWidgets('hasRetry=false 时无重试按钮', (tester) async {
      await tester.pumpWidget(
        wrap(
          PlaybackErrorOverlay(
            message: '无法播放',
            isRetrying: false,
            hasRetry: false,
            onRetry: () {},
            onDismiss: () {},
          ),
        ),
      );

      expect(find.text('转码重试'), findsNothing);
    });

    testWidgets('重试按钮触发回调', (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        wrap(
          PlaybackErrorOverlay(
            message: '无法播放',
            isRetrying: false,
            hasRetry: true,
            onRetry: () => retried++,
            onDismiss: () {},
          ),
        ),
      );

      await tester.tap(find.text('转码重试'));
      expect(retried, 1);
    });

    testWidgets('isRetrying 时按钮禁用并显示进度指示器', (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        wrap(
          PlaybackErrorOverlay(
            message: '无法播放',
            isRetrying: true,
            hasRetry: true,
            onRetry: () => retried++,
            onDismiss: () {},
          ),
        ),
      );

      expect(find.text('转码重试'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      final button = tester.widget<FilledButton>(
        find.byType(FilledButton),
      );
      expect(button.onPressed, isNull);
      expect(retried, 0);
    });
  });

  group('ExpandableOverviewSection', () {
    testWidgets('空简介展示占位文案', (tester) async {
      await tester.pumpWidget(
        wrap(const ExpandableOverviewSection(overview: '   ')),
      );

      expect(find.text('暂无简介'), findsOneWidget);
      expect(find.text('展开'), findsNothing);
    });

    testWidgets('短文本不显示展开按钮', (tester) async {
      await tester.pumpWidget(
        wrap(const ExpandableOverviewSection(overview: '一段很短的简介。')),
      );

      expect(find.text('一段很短的简介。'), findsOneWidget);
      expect(find.text('展开'), findsNothing);
    });

    testWidgets('长文本可展开与收起', (tester) async {
      final longText = '这是一个非常长的剧情简介。' * 10;
      await tester.pumpWidget(
        wrap(ExpandableOverviewSection(overview: longText), width: 300),
      );
      await tester.pumpAndSettle();

      expect(find.text('展开'), findsOneWidget);

      await tester.tap(find.text('展开'));
      await tester.pumpAndSettle();
      expect(find.text('收起'), findsOneWidget);

      await tester.tap(find.text('收起'));
      await tester.pumpAndSettle();
      expect(find.text('展开'), findsOneWidget);
    });

    testWidgets('简介变化时重置为收起状态', (tester) async {
      final longText = '这是一个非常长的剧情简介。' * 10;
      await tester.pumpWidget(
        wrap(ExpandableOverviewSection(overview: longText), width: 300),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('展开'));
      await tester.pumpAndSettle();
      expect(find.text('收起'), findsOneWidget);

      // 同位置替换为另一个长简介：状态保留但展开状态重置。
      final otherLongText = '另一段很长很长的剧情简介。' * 10;
      await tester.pumpWidget(
        wrap(ExpandableOverviewSection(overview: otherLongText), width: 300),
      );
      await tester.pumpAndSettle();

      expect(find.text('展开'), findsOneWidget);
    });
  });

  group('MediaImage', () {
    testWidgets('file:// 不存在的路径降级为占位图', (tester) async {
      await tester.pumpWidget(
        wrap(const MediaImage(url: 'file:///nonexistent/poster.png')),
      );
      await tester.pump();

      expect(find.byIcon(Icons.movie_rounded), findsOneWidget);
    });

    testWidgets('网络图先展示加载占位', (tester) async {
      await tester.pumpWidget(
        wrap(const MediaImage(url: 'https://demo.local/poster.png')),
      );

      // 首帧显示 shimmer 占位（网络请求被测试环境拦截）。
      expect(find.byType(Container), findsWidgets);
    });
  });

  group('PosterCard', () {
    testWidgets('无海报时降级，点击触发 onTap', (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        wrap(
          PosterCard(
            mediaItem: item(posterUrl: null),
            onTap: () => tapped++,
          ),
        ),
      );

      expect(find.text('Inception'), findsOneWidget);
      expect(find.text('7.5'), findsOneWidget); // 评分徽标

      await tester.tap(find.byType(InkWell));
      expect(tapped, 1);
    });

    testWidgets('评分徽标展示评分数值，无评分显示占位', (tester) async {
      await tester.pumpWidget(
        wrap(PosterCard(mediaItem: item(rating: 8.8))),
      );

      expect(find.text('8.8'), findsOneWidget);

      await tester.pumpWidget(wrap(PosterCard(mediaItem: item(rating: 0))));
      expect(find.text('--'), findsOneWidget);
    });

    testWidgets('继续播放徽标与进度条条件渲染', (tester) async {
      await tester.pumpWidget(
        wrap(
          PosterCard(
            mediaItem: item(),
            isContinueWatching: true,
            progress: 0.5,
          ),
        ),
      );

      expect(find.text('继续播放'), findsOneWidget);

      await tester.pumpWidget(
        wrap(PosterCard(mediaItem: item())),
      );
      expect(find.text('继续播放'), findsNothing);
    });

    testWidgets('收藏徽标条件渲染', (tester) async {
      await tester.pumpWidget(
        wrap(PosterCard(mediaItem: item(), isFavorite: true)),
      );
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);

      await tester.pumpWidget(wrap(PosterCard(mediaItem: item())));
      expect(find.byIcon(Icons.favorite_rounded), findsNothing);
    });
  });
}
