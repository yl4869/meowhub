import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meowhub/data/datasources/local_nfo_parser.dart';

/// NFO 元数据解析测试：movie / episodedetails / tvshow 三种根节点、
/// 图片路径绝对化、损坏文件安全返回 null。
void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('meowhub_nfo_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  File writeNfo(String name, String content) {
    final f = File('${tempDir.path}/$name')..writeAsStringSync(content);
    return f;
  }

  test('解析 movie NFO', () {
    final f = writeNfo('movie.nfo', '''
<movie>
  <title>盗梦空间</title>
  <originaltitle>Inception</originaltitle>
  <year>2010</year>
  <plot>梦境嵌套</plot>
  <rating>8.8</rating>
  <thumb>poster.jpg</thumb>
</movie>
''');
    final m = LocalNfoParser.tryParse(f);
    expect(m, isNotNull);
    expect(m!.type, NfoType.movie);
    expect(m.title, '盗梦空间');
    expect(m.originalTitle, 'Inception');
    expect(m.year, 2010);
    expect(m.rating, 8.8);
    // 相对路径被绝对化到 NFO 所在目录
    expect(m.thumb, '${tempDir.path}/poster.jpg');
  });

  test('解析 episodedetails NFO 含季集号', () {
    final f = writeNfo('ep.nfo', '''
<episodedetails>
  <title>第一集</title>
  <showtitle>三体</showtitle>
  <season>1</season>
  <episode>5</episode>
</episodedetails>
''');
    final m = LocalNfoParser.tryParse(f);
    expect(m, isNotNull);
    expect(m!.type, NfoType.episode);
    expect(m.showTitle, '三体');
    expect(m.seasonNumber, 1);
    expect(m.episodeNumber, 5);
  });

  test('解析 tvshow NFO', () {
    final f = writeNfo('tvshow.nfo', '''
<tvshow>
  <title>绝命毒师</title>
  <year>2008</year>
</tvshow>
''');
    final m = LocalNfoParser.tryParse(f);
    expect(m, isNotNull);
    expect(m!.type, NfoType.tvshow);
    expect(m.title, '绝命毒师');
  });

  test('绝对路径与 URL 图片不改写', () {
    final f = writeNfo('movie.nfo', '''
<movie>
  <title>t</title>
  <thumb>http://host/img.jpg</thumb>
</movie>
''');
    final m = LocalNfoParser.tryParse(f);
    expect(m!.thumb, 'http://host/img.jpg');
  });

  test('fanart 子元素解析为绝对路径', () {
    final f = writeNfo('movie.nfo', '''
<movie>
  <title>t</title>
  <fanart><thumb>backdrop.jpg</thumb></fanart>
</movie>
''');
    final m = LocalNfoParser.tryParse(f);
    expect(m!.fanart, '${tempDir.path}/backdrop.jpg');
  });

  test('未知根节点返回 null', () {
    final f = writeNfo('x.nfo', '<artist><title>t</title></artist>');
    expect(LocalNfoParser.tryParse(f), isNull);
  });

  test('损坏 XML 返回 null 而不抛异常', () {
    final f = writeNfo('bad.nfo', '<movie><title>broken');
    expect(LocalNfoParser.tryParse(f), isNull);
  });

  test('parseForVideo 按候选顺序找到同名 NFO', () {
    final video = File('${tempDir.path}/Episode.01.mp4')..writeAsStringSync('');
    writeNfo('Episode.01.nfo', '''
<episodedetails>
  <title>ep1</title>
  <season>2</season>
  <episode>7</episode>
</episodedetails>
''');
    final m = LocalNfoParser.parseForVideo(video);
    expect(m, isNotNull);
    expect(m!.type, NfoType.episode);
    expect(m.seasonNumber, 2);
    expect(m.episodeNumber, 7);
  });

  test('无 NFO 文件返回 null', () {
    final video = File('${tempDir.path}/no_nfo.mp4')..writeAsStringSync('');
    expect(LocalNfoParser.parseForVideo(video), isNull);
  });
}
