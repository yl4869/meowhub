import 'package:flutter_test/flutter_test.dart';

import 'package:meowhub/data/models/emby/emby_image_tags_dto.dart';
import 'package:meowhub/data/models/emby/emby_media_item_dto.dart';
import 'package:meowhub/data/models/emby/emby_media_mapper.dart';
import 'package:meowhub/domain/entities/media_item.dart';
import 'package:meowhub/domain/entities/watch_history_item.dart';

/// Emby DTO -> 领域实体映射测试：图片 URL 拼接、播放进度换算、
/// 演职员回退策略、稳定数值 ID、原名回退。
void main() {
  EmbyMediaItemDto dto({
    String id = 'item-1',
    String name = '影片',
    String? originalTitle,
    String? type = 'Movie',
    int? runTimeTicks,
    int? playbackPositionTicks,
    List<EmbyPersonDto> people = const [],
    EmbyImageTagsDto? imageTags,
  }) {
    return EmbyMediaItemDto(
      id: id,
      name: name,
      originalTitle: originalTitle,
      type: type,
      runTimeTicks: runTimeTicks,
      imageTags: imageTags,
      people: people,
      userData: playbackPositionTicks == null
          ? null
          : EmbyUserDataDto(playbackPositionTicks: playbackPositionTicks),
    );
  }

  test('基础字段映射', () {
    final item = dto(
      runTimeTicks: 100000000, // 10s
      imageTags: const EmbyImageTagsDto(primary: 'tag1'),
    ).toEntity(
      serverUrl: 'http://s:8096',
      sourceType: WatchSourceType.emby,
    );

    expect(item.title, '影片');
    expect(item.originalTitle, '影片'); // 空原名回退到标题
    expect(item.type, MediaType.movie);
    expect(item.sourceType, WatchSourceType.emby);
    expect(
      item.posterUrl,
      'http://s:8096/emby/Items/item-1/Images/Primary?tag=tag1&maxHeight=720',
    );
  });

  test('原名非空时保留原名', () {
    final item = dto(originalTitle: 'Original').toEntity(
      serverUrl: 'http://s:8096',
      sourceType: WatchSourceType.emby,
    );
    expect(item.originalTitle, 'Original');
  });

  test('Episode 类型归一为 series', () {
    final item = dto(type: 'Episode').toEntity(
      serverUrl: 'http://s:8096',
      sourceType: WatchSourceType.emby,
    );
    expect(item.type, MediaType.series);
  });

  test('播放进度：ticks 换算为 Duration', () {
    final item = dto(
      runTimeTicks: 200000000, // 20s
      playbackPositionTicks: 50000000, // 5s
    ).toEntity(serverUrl: 'http://s:8096', sourceType: WatchSourceType.emby);

    expect(item.playbackProgress, isNotNull);
    expect(item.playbackProgress!.position, const Duration(seconds: 5));
    expect(item.playbackProgress!.duration, const Duration(seconds: 20));
    expect(item.playbackProgress!.fraction, closeTo(0.25, 0.0001));
  });

  test('无时长时不产生播放进度', () {
    final item = dto().toEntity(
      serverUrl: 'http://s:8096',
      sourceType: WatchSourceType.emby,
    );
    expect(item.playbackProgress, isNull);
  });

  test('演职员：空名过滤，角色回退策略', () {
    final item = dto(people: [
      const EmbyPersonDto(name: 'Actor A', role: '主角'),
      const EmbyPersonDto(name: '   '), // 空名过滤
      const EmbyPersonDto(name: 'Director B', type: 'Director'),
      const EmbyPersonDto(name: 'Crew C'),
    ]).toEntity(serverUrl: 'http://s:8096', sourceType: WatchSourceType.emby);

    expect(item.cast, hasLength(3));
    expect(item.cast[0].characterName, '主角');
    expect(item.cast[1].characterName, 'Director'); // role 空用 type
    expect(item.cast[2].characterName, '演职员'); // 都空用默认
  });

  test('playUrl 仅在带 accessToken 时生成', () {
    final withoutToken = dto().toEntity(
      serverUrl: 'http://s:8096',
      sourceType: WatchSourceType.emby,
    );
    expect(withoutToken.playUrl, isNull);

    final withToken = dto().toEntity(
      serverUrl: 'http://s:8096',
      sourceType: WatchSourceType.emby,
      accessToken: 'tok',
    );
    expect(
      withToken.playUrl,
      'http://s:8096/emby/Videos/item-1/stream?Static=true&api_key=tok',
    );
  });

  test('稳定数值 ID 与 MediaIdGenerator 语义一致', () {
    final a = dto(id: 'stable-x').toEntity(
      serverUrl: 'http://s:8096',
      sourceType: WatchSourceType.emby,
    );
    final b = dto(id: 'stable-x').toEntity(
      serverUrl: 'http://s:8096',
      sourceType: WatchSourceType.emby,
    );
    expect(a.id, b.id);
    expect(a.id, greaterThan(0));
    // 数字 id 字符串走 int 解析
    final numeric = dto(id: '4242').toEntity(
      serverUrl: 'http://s:8096',
      sourceType: WatchSourceType.emby,
    );
    expect(numeric.id, 4242);
  });

  test('无图片标签时 posterUrl 为空', () {
    final item = dto().toEntity(
      serverUrl: 'http://s:8096',
      sourceType: WatchSourceType.emby,
    );
    expect(item.posterUrl, isNull);
    expect(item.backdropUrl, isNull);
  });
}
