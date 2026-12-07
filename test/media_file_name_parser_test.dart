import 'package:flutter_test/flutter_test.dart';

import 'package:meowhub/data/services/media_file_name_parser.dart';

/// MediaFileNameParser 纯字符串解析测试。
/// 覆盖：SxxExx / EP## / E## / 中文集数 / 年份 / 裸数字 识别，
/// 以及标题清洗、分集编号补齐、扩展名工具。
void main() {
  group('parseFilename - 剧集识别', () {
    test('SxxExx 格式识别季/集与标题', () {
      final r = MediaFileNameParser.parseFilename('Breaking.Bad.S01E05.1080p.mkv');
      expect(r.mediaType, 'series');
      expect(r.seasonNum, 1);
      expect(r.episodeNum, 5);
      expect(r.title, 'Breaking Bad');
    });

    test('s10e12 小写两位数季集号', () {
      final r = MediaFileNameParser.parseFilename('show.s10e12.mkv');
      expect(r.seasonNum, 10);
      expect(r.episodeNum, 12);
    });

    test('EP## 格式识别集数', () {
      final r = MediaFileNameParser.parseFilename('My Show.Ep03.mkv');
      expect(r.mediaType, 'series');
      expect(r.episodeNum, 3);
      expect(r.title, 'My Show');
    });

    test('E## 格式识别集数', () {
      final r = MediaFileNameParser.parseFilename('My Show.E07.mkv');
      expect(r.mediaType, 'series');
      expect(r.episodeNum, 7);
    });

    test('中文集数识别', () {
      final r = MediaFileNameParser.parseFilename('三体.第5集.mkv');
      expect(r.mediaType, 'series');
      expect(r.episodeNum, 5);
      expect(r.title, '三体');
    });

    test('单词前缀字母不误判 E## 模式', () {
      // "TitleE03" 中 E 前是字母，不能当成 E03 集数
      final r = MediaFileNameParser.parseFilename('TitleE03.mkv');
      expect(r.episodeNum, isNull);
    });

    test('裸数字文件名识别为集数', () {
      final r = MediaFileNameParser.parseFilename('01.mkv');
      expect(r.mediaType, 'series');
      expect(r.episodeNum, 1);
    });
  });

  group('parseFilename - 电影识别', () {
    test('提取年份并清洗标题', () {
      final r = MediaFileNameParser.parseFilename('Inception.2010.1080p.mkv');
      expect(r.mediaType, 'movie');
      expect(r.year, 2010);
      expect(r.title, 'Inception');
    });

    test('无年份电影保留标题', () {
      final r = MediaFileNameParser.parseFilename('Some.Movie.mkv');
      expect(r.mediaType, 'movie');
      expect(r.year, isNull);
      expect(r.title, 'Some Movie');
    });
  });

  group('cleanTitle', () {
    test('分隔符替换为空格并去除画质标签', () {
      expect(
        MediaFileNameParser.cleanTitle('Breaking.Bad.1080p.BluRay'),
        'Breaking Bad',
      );
    });

    test('合并空白并去除尾部破折号', () {
      expect(MediaFileNameParser.cleanTitle('a  .  b -'), 'a b');
    });

    test('质量标签大小写不敏感（标签表内词条）', () {
      expect(MediaFileNameParser.cleanTitle('Movie.4K.BluRay'), 'Movie');
      expect(MediaFileNameParser.cleanTitle('Movie.4k.bluray'), 'Movie');
    });

    test('标签表外的质量词保留（如 HDRip）', () {
      // 当前质量标签表不含 HDRip，清理后应保留原标题词
      expect(MediaFileNameParser.cleanTitle('Movie.4K.HDRip'), 'Movie HDRip');
    });
  });

  group('assignEpisodeNumbers', () {
    test('已有集数保留，缺失按顺序补齐且跳过已用值', () {
      // a 无集数, S01E03=3, b 无集数
      expect(
        MediaFileNameParser.assignEpisodeNumbers([
          'a.mp4',
          'S01E03.mkv',
          'b.mp4',
        ]),
        [1, 3, 2],
      );
    });

    test('全部可解析时原样返回', () {
      expect(
        MediaFileNameParser.assignEpisodeNumbers(['E02.mkv', 'E05.mkv']),
        [2, 5],
      );
    });

    test('裸数字与尾部数字识别', () {
      expect(
        MediaFileNameParser.assignEpisodeNumbers(['03.mkv', 'show - 07.mkv']),
        [3, 7],
      );
    });
  });

  group('路径工具', () {
    test('extension 返回扩展名', () {
      expect(MediaFileNameParser.extension('/a/b/c.MP4'), '.MP4');
      expect(MediaFileNameParser.extension('noext'), '');
    });

    test('basenameWithoutExtension 处理路径与文件名', () {
      expect(MediaFileNameParser.basenameWithoutExtension('/a/b/c.mp4'), 'c');
      expect(MediaFileNameParser.basenameWithoutExtension('plain.mkv'), 'plain');
    });
  });
}
