import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meowhub/data/datasources/local_media_scanner.dart';

/// 在临时目录下创建源 A / 源 B 两棵目录树，验证扫描删除域的隔离与失败根保护。
void main() {
  late Directory tempRoot;
  late Directory sourceA;
  late Directory sourceB;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('meowhub_scanner_test_');
    sourceA = Directory('${tempRoot.path}/sourceA')..createSync();
    sourceB = Directory('${tempRoot.path}/sourceB')..createSync();
  });

  tearDown(() {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  // 创建一个视频文件并返回其绝对路径与 mtime。
  ({String path, int mtime}) createVideo(Directory dir, String name) {
    final file = File('${dir.path}/$name');
    file.writeAsStringSync('');
    final stat = file.statSync();
    return (path: file.path, mtime: stat.modified.millisecondsSinceEpoch);
  }

  test('扫描源B不会删除源A的文件', () async {
    final a1 = createVideo(sourceA, 'a1.mp4');
    final a2 = createVideo(sourceA, 'a2.mkv');
    final b1 = createVideo(sourceB, 'b1.mp4');

    final knownFiles = <String, int>{
      a1.path: a1.mtime,
      a2.path: a2.mtime,
      b1.path: b1.mtime,
    };

    final result = await LocalMediaScanner.runScan([sourceB.path], knownFiles);

    expect(result.deletedPaths, isEmpty,
        reason: '扫描源B时不得删除源A下的文件');
    expect(result.failedRootPaths, isEmpty);
  });

  test('源A下已消失的文件会被删除', () async {
    final a1 = createVideo(sourceA, 'a1.mp4');
    final a2 = createVideo(sourceA, 'a2.mkv');

    // a2 仍存在，但额外记录一个已消失的路径。
    final missingPath = '${sourceA.path}/gone.mp4';
    final knownFiles = <String, int>{
      a1.path: a1.mtime,
      a2.path: a2.mtime,
      missingPath: 123,
    };

    final result = await LocalMediaScanner.runScan([sourceA.path], knownFiles);

    expect(result.deletedPaths, contains(missingPath));
    expect(result.deletedPaths, isNot(contains(a1.path)));
    expect(result.deletedPaths, isNot(contains(a2.path)));
  });

  test('不存在的根路径下文件不会被删除（失败根保护）', () async {
    const missingRoot = '/nonexistent-root-xxx';
    final knownFiles = <String, int>{
      '$missingRoot/some.mp4': 1,
      '$missingRoot/sub/dir.mp4': 2,
    };

    final result =
        await LocalMediaScanner.runScan([missingRoot], knownFiles);

    expect(result.deletedPaths, isEmpty,
        reason: '根路径枚举失败时不得删除其下文件');
    expect(result.failedRootPaths, contains(missingRoot));
  });

  test('空根路径列表不会删除任何文件', () async {
    final a1 = createVideo(sourceA, 'a1.mp4');
    final knownFiles = <String, int>{a1.path: a1.mtime};

    final result = await LocalMediaScanner.runScan([], knownFiles);

    expect(result.deletedPaths, isEmpty);
  });

  test('子目录读取失败时整个根不参与删除', () async {
    if (Platform.isWindows) return; // chmod 场景仅适用 POSIX
    final a1 = createVideo(sourceA, 'a1.mp4');
    final sub = Directory('${sourceA.path}/sub')..createSync();
    final subVideo = File('${sub.path}/sub1.mp4')..writeAsStringSync('');
    final subStat = subVideo.statSync();
    final knownFiles = <String, int>{
      a1.path: a1.mtime,
      subVideo.path: subStat.modified.millisecondsSinceEpoch,
    };

    Process.runSync('chmod', ['000', sub.path]);
    addTearDown(() {
      Process.runSync('chmod', ['755', sub.path]);
    });

    final result =
        await LocalMediaScanner.runScan([sourceA.path], knownFiles);

    final isRootUser =
        Process.runSync('id', ['-u']).stdout.toString().trim() == '0';
    if (isRootUser) return; // root 绕过权限位，无法模拟读取失败

    expect(result.deletedPaths, isEmpty,
        reason: '子目录不可读时不得删除其中文件');
    expect(result.failedRootPaths, contains(sourceA.path));
  });
}
