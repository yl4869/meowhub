import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/local_media_scan_result.dart';
import 'local_file_resolver.dart';
import 'local_nfo_parser.dart';

class LocalMediaScanner {
  LocalMediaScanner._();

  static const _videoExtensions = {
    '.mp4', '.mkv', '.avi', '.mov', '.wmv', '.flv', '.webm', '.ts', '.m4v',
  };

  static const _imageNames = {
    'poster.jpg', 'poster.png', 'folder.jpg', 'folder.png',
    'cover.jpg', 'cover.png', 'default.jpg', 'default.png',
  };

  static const _fanartNames = {
    'fanart.jpg', 'fanart.png', 'backdrop.jpg', 'backdrop.png',
    'background.jpg', 'background.png',
  };

  static const _seasonFolderPattern = r'^[Ss](?:eason)?[_\s.-]*(\d{1,2})$';
  static const _tvEpisodePattern = r'[Ss](\d{1,2})[Ee](\d{1,2})';
  static const _epPattern = r'(?:^|[. _\-\[\(])[Ee][Pp](\d{1,3})(?:$|[. _\-\]\)])';
  static const _ePattern = r'(?:^|[. _\-\[\(])[Ee](\d{1,3})(?:$|[. _\-\]\)])';
  static const _chineseEpisodePattern = r'第\s*(\d{1,3})\s*[集話话回]';
  static const _bareNumberPattern = r'^(\d{1,3})$';
  static const _yearPattern = r'[[({.](\d{4})[\])}.]';
  static const _qualityTags = [
    '1080p', '720p', '480p', '2160p', '4k', '4K',
    'web-dl', 'WEB-DL', 'bluray', 'BLURAY', 'BluRay',
    'h264', 'H264', 'h265', 'H265', 'x264', 'x265',
    'hevc', 'HEVC', 'aac', 'AAC', 'dts', 'DTS',
    'ddp', 'dd+', 'atmos', 'ATMOS',
    'remux', 'REMUX', 'proper', 'PROPER',
    'extended', 'EXTENDED', "directors", "DIRECTORS",
    'imax', 'IMAX',
  ];

  /// Run a full scan for the given root paths.
  /// This is intended to be called from an Isolate via [runInIsolate].
  static Future<LocalMediaScanResult> runScan(
    List<String> rootPaths,
    Map<String, int> knownFiles,
  ) async {
    final stopwatch = Stopwatch()..start();
    final errors = <String>[];
    final failedRootPaths = <String>[];

    debugPrint('[LocalMedia][Scanner] ===== Isolate 扫描开始 =====');
    debugPrint('[LocalMedia][Scanner] 根路径: $rootPaths');
    debugPrint('[LocalMedia][Scanner] 已知文件数: ${knownFiles.length}');

    final enumerated = <_FileEntry>[];
    for (final rootPath in rootPaths) {
      final before = enumerated.length;
      enumerated.addAll(_enumerateFiles(rootPath, rootPath, errors, failedRootPaths));
      debugPrint('[LocalMedia][Scanner] 枚举路径 "$rootPath": 找到 ${enumerated.length - before} 个视频文件');
    }
    if (failedRootPaths.isNotEmpty) {
      debugPrint('[LocalMedia][Scanner] 枚举失败的根路径 (${failedRootPaths.length} 个): $failedRootPaths');
    }
    debugPrint('[LocalMedia][Scanner] 枚举总计: ${enumerated.length} 个视频文件');
    if (errors.isNotEmpty) {
      debugPrint('[LocalMedia][Scanner] 枚举过程中有 ${errors.length} 个错误:');
      for (final e in errors) {
        debugPrint('[LocalMedia][Scanner]   - $e');
      }
    }

    final diff = _diff(enumerated, knownFiles, rootPaths, failedRootPaths);
    debugPrint('[LocalMedia][Scanner] Diff 结果: 新增=${diff.added.length}, 变更=${diff.changed.length}, 删除=${diff.deleted.length}');

    final newAndChangedFiles = <ScannedFileMetadata>[];

    for (final entry in [...diff.added, ...diff.changed]) {
      final metadata = _extractMetadata(entry);
      newAndChangedFiles.add(metadata);
    }

    debugPrint('[LocalMedia][Scanner] 元数据提取完成: ${newAndChangedFiles.length} 个文件');
    for (final f in newAndChangedFiles) {
      debugPrint('[LocalMedia][Scanner]   文件: ${f.fileName} | type=${f.mediaType} | title="${f.title}" | seriesId=${f.seriesId ?? "无"} | S${f.seasonNumber}E${f.episodeNumber} | poster=${f.posterPath != null ? "有" : "无"} | nfo=${f.nfoPath != null ? "有" : "无"}');
    }

    // Post-process: group unclassified files from multi-video folders into series
    final groupedFiles = _postProcessFolderGrouping(
      newAndChangedFiles,
      rootPaths,
    );
    final groupedCount = groupedFiles
        .where((f) => f.mediaType == 'series' && f.seriesId != null)
        .length;
    final previouslySeriesCount = newAndChangedFiles
        .where((f) => f.mediaType == 'series' && f.seriesId != null)
        .length;
    if (groupedCount > previouslySeriesCount) {
      debugPrint('[LocalMedia][Scanner] 文件夹分组: 新增 ${groupedCount - previouslySeriesCount} 个系列文件');
    }

    final series = _detectSeries(groupedFiles);
    debugPrint('[LocalMedia][Scanner] 系列检测完成: ${series.length} 个系列');
    for (final s in series) {
      debugPrint('[LocalMedia][Scanner]   系列: id=${s.id} | title="${s.title}" | poster=${s.posterPath != null ? "有" : "无"}');
    }

    stopwatch.stop();
    debugPrint('[LocalMedia][Scanner] ===== Isolate 扫描结束, 耗时: ${stopwatch.elapsed} =====');
    return LocalMediaScanResult(
      newFiles: diff.added
          .map((e) => groupedFiles.firstWhere((f) => f.filePath == e.path))
          .toList(),
      changedFiles: diff.changed
          .map((e) => groupedFiles.firstWhere((f) => f.filePath == e.path))
          .toList(),
      deletedPaths: diff.deleted,
      newSeries: series,
      scanDuration: stopwatch.elapsed,
      totalScanned: enumerated.length,
      errors: errors,
      failedRootPaths: failedRootPaths,
    );
  }

  // --- Private implementation ---

  static List<_FileEntry> _enumerateFiles(
    String rootPath,
    String rootForRelative,
    List<String> errors, [
    List<String>? failedRootPaths,
  ]) {
    final entries = <_FileEntry>[];
    final dir = Directory(rootPath);
    if (!dir.existsSync()) {
      final msg = '目录不存在或无法访问: $rootPath';
      debugPrint('[LocalMedia][Scanner]   _enumerateFiles: $msg');
      errors.add(msg);
      // 根下任何路径无法枚举时，整个根都不可信，避免把未枚举到的文件当删除。
      failedRootPaths?.add(rootForRelative);
      return entries;
    }

    try {
      final contents = dir.listSync();
      debugPrint('[LocalMedia][Scanner]   _enumerateFiles: 目录 "$rootPath" 包含 ${contents.length} 个子项');
      for (final entity in contents) {
        if (entity is File) {
          final ext = _extension(entity.path).toLowerCase();
          if (_videoExtensions.contains(ext)) {
            final stat = entity.statSync();
            final parentFolder = entity.parent.path;
            entries.add(_FileEntry(
              path: entity.path,
              mtime: stat.modified.millisecondsSinceEpoch,
              size: stat.size,
              parentFolder: parentFolder,
            ));
            debugPrint('[LocalMedia][Scanner]     -> 视频文件: ${entity.path}');
          }
        } else if (entity is Directory) {
          final name = entity.path.split(Platform.pathSeparator).last;
          if (name.startsWith('.')) {
            debugPrint('[LocalMedia][Scanner]     -> 跳过隐藏目录: $name');
            continue; // skip hidden dirs
          }
          entries.addAll(
            _enumerateFiles(entity.path, rootForRelative, errors, failedRootPaths),
          );
        }
      }
    } catch (e) {
      final msg = '无法读取目录 "$rootPath": $e';
      debugPrint('[LocalMedia][Scanner]   _enumerateFiles: $msg');
      errors.add(msg);
      // 子目录读取失败同样使整个根不可信：该根下的已知文件不得参与删除判定。
      failedRootPaths?.add(rootForRelative);
    }

    return entries;
  }

  static _ScanDiff _diff(
    List<_FileEntry> enumerated,
    Map<String, int> knownFiles,
    List<String> rootPaths,
    List<String> failedRootPaths,
  ) {
    final added = <_FileEntry>[];
    final changed = <_FileEntry>[];
    final enumeratedPaths = <String>{};

    for (final entry in enumerated) {
      enumeratedPaths.add(entry.path);
      final knownMtime = knownFiles[entry.path];
      if (knownMtime == null) {
        added.add(entry);
      } else if (knownMtime != entry.mtime) {
        changed.add(entry);
      }
    }

    final deleted = knownFiles.keys.where((path) {
      // 仅当本次扫描未再次枚举到该文件时才可能删除。
      if (enumeratedPaths.contains(path)) return false;
      // 删除域限定：只允许删除位于本次扫描根路径前缀下的文件。
      if (!_isUnderAny(path, rootPaths)) return false;
      // 失败根保护：枚举失败的根路径下不删除任何文件。
      if (_isUnderAny(path, failedRootPaths)) return false;
      return true;
    }).toList();

    return _ScanDiff(added: added, changed: changed, deleted: deleted);
  }

  /// 判断 [path] 是否等于 [roots] 中某个根，或位于其（以路径分隔符结尾的）前缀下。
  /// [roots] 为空时返回 false（对应删除域为空）。
  static bool _isUnderAny(String path, List<String> roots) {
    for (final root in roots) {
      if (path == root) return true;
      final normalized = root.endsWith(Platform.pathSeparator)
          ? root
          : '$root${Platform.pathSeparator}';
      if (path.startsWith(normalized)) return true;
    }
    return false;
  }

  static ScannedFileMetadata _extractMetadata(_FileEntry entry) {
    final file = File(entry.path);
    final fileName = entry.path.split(Platform.pathSeparator).last;
    final fileSize = entry.size;
    final mtime = entry.mtime;

    debugPrint('[LocalMedia][Scanner]   --- 提取元数据: $fileName ---');
    debugPrint('[LocalMedia][Scanner]     路径: ${entry.path}');
    debugPrint('[LocalMedia][Scanner]     大小: $fileSize bytes, mtime: $mtime');
    debugPrint('[LocalMedia][Scanner]     父目录: ${entry.parentFolder}');

    // Layer 1: NFO parsing
    final nfoMetadata = LocalNfoParser.parseForVideo(file);
    if (nfoMetadata != null) {
      debugPrint('[LocalMedia][Scanner]     NFO 解析成功: type=${nfoMetadata.type.name}, title="${nfoMetadata.title}", showTitle="${nfoMetadata.showTitle}", S${nfoMetadata.seasonNumber}E${nfoMetadata.episodeNumber}, year=${nfoMetadata.year}, thumb=${nfoMetadata.thumb != null ? "有" : "无"}');
    } else {
      debugPrint('[LocalMedia][Scanner]     NFO: 未找到或解析失败');
    }

    // Layer 2: Same-name images
    final posterPath = _findImage(file, isPoster: true);
    final backdropPath = _findImage(file, isPoster: false);
    debugPrint('[LocalMedia][Scanner]     图片: poster=${posterPath != null ? posterPath.split("/").last : "无"}, backdrop=${backdropPath != null ? backdropPath.split("/").last : "无"}');

    // Layer 3: Filename parsing
    final parsed = _parseFilename(fileName);
    debugPrint('[LocalMedia][Scanner]     文件名解析: title="${parsed.title}", originalTitle="${parsed.originalTitle}", year=${parsed.year}, type=${parsed.mediaType}, S${parsed.seasonNum}E${parsed.episodeNum}');

    // Determine media type and season/episode info
    final seasonMatch = RegExp(
      _seasonFolderPattern,
      caseSensitive: false,
    ).firstMatch(entry.parentFolder.split(Platform.pathSeparator).last);

    var mediaType = parsed.mediaType ?? 'movie';
    int? seasonNumber;
    int? episodeNumber;
    String? seriesTitle;

    if (nfoMetadata != null && nfoMetadata.type == NfoType.episode) {
      mediaType = 'series';
      seasonNumber = nfoMetadata.seasonNumber;
      episodeNumber = nfoMetadata.episodeNumber;
      seriesTitle = nfoMetadata.showTitle;
      debugPrint('[LocalMedia][Scanner]     类型判断: NFO 剧集 -> series, seriesTitle="$seriesTitle"');
    } else if (parsed.seasonNum != null && parsed.episodeNum != null) {
      mediaType = 'series';
      seasonNumber = parsed.seasonNum;
      episodeNumber = parsed.episodeNum;
      debugPrint('[LocalMedia][Scanner]     类型判断: 文件名 SxxExx -> series');
    } else if (parsed.episodeNum != null) {
      // Episode number detected via EP##, E##, Chinese, or bare number patterns
      mediaType = 'series';
      seasonNumber = parsed.seasonNum ?? 1;
      episodeNumber = parsed.episodeNum;
      debugPrint('[LocalMedia][Scanner]     类型判断: 文件名剧集模式(EP/中文/数字) -> series, S${seasonNumber}E$episodeNumber');
    } else if (seasonMatch != null) {
      mediaType = 'series';
      seasonNumber = int.tryParse(seasonMatch.group(1) ?? '');
      debugPrint('[LocalMedia][Scanner]     类型判断: 季文件夹匹配 -> series, season=$seasonNumber');
    } else {
      debugPrint('[LocalMedia][Scanner]     类型判断: 未匹配系列特征 -> movie');
    }

    final foundSeriesFolder = _findSeriesFolder(entry.path);
    debugPrint('[LocalMedia][Scanner]     系列文件夹检测: ${foundSeriesFolder ?? "未找到"}');

    // Only set seriesId for files classified as series episodes.
    // Standalone movies should not get a seriesId even if _findSeriesFolder
    // returns a folder path (e.g., their own parent directory).
    final seriesId = mediaType == 'series'
        ? (seriesTitle != null
            ? LocalFileResolver.stableHash(seriesTitle).toString()
            : (foundSeriesFolder != null
                ? LocalFileResolver.stableHash(foundSeriesFolder).toString()
                : null))
        : null;
    debugPrint('[LocalMedia][Scanner]     最终 seriesId: ${seriesId ?? "null"}');

    final title = nfoMetadata?.title ??
        parsed.title ??
        LocalFileResolver.titleFromPath(entry.path);
    debugPrint('[LocalMedia][Scanner]     最终标题: "$title"');

    return ScannedFileMetadata(
      filePath: entry.path,
      fileName: fileName,
      fileSize: fileSize,
      mtime: mtime,
      parentFolder: entry.parentFolder,
      mediaType: mediaType,
      title: title,
      originalTitle: nfoMetadata?.originalTitle ?? parsed.originalTitle,
      overview: nfoMetadata?.plot,
      year: nfoMetadata?.year ?? parsed.year,
      rating: nfoMetadata?.rating,
      posterPath: nfoMetadata?.thumb ?? posterPath,
      backdropPath: nfoMetadata?.fanart ?? backdropPath,
      seriesId: seriesId,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      nfoPath: nfoMetadata != null ? '${file.parent.path}/.nfo' : null,
    );
  }

  static List<SeriesMetadata> _detectSeries(List<ScannedFileMetadata> files) {
    debugPrint('[LocalMedia][Scanner] --- 开始系列检测, 候选文件: ${files.length} ---');
    final series = <String, SeriesMetadata>{};

    for (final file in files) {
      if (file.mediaType != 'series') {
        debugPrint('[LocalMedia][Scanner]   跳过: ${file.fileName} (type=${file.mediaType})');
        continue;
      }
      if (file.seriesId == null) {
        debugPrint('[LocalMedia][Scanner]   跳过: ${file.fileName} (seriesId=null)');
        continue;
      }

      if (series.containsKey(file.seriesId)) {
        debugPrint('[LocalMedia][Scanner]   跳过: ${file.fileName} (seriesId=${file.seriesId} 已存在)');
        continue;
      }

      final seriesFolder = _findSeriesFolder(file.filePath);
      if (seriesFolder == null) {
        debugPrint('[LocalMedia][Scanner]   跳过: ${file.fileName} (找不到系列文件夹)');
        continue;
      }

      debugPrint('[LocalMedia][Scanner]   检测系列: seriesId=${file.seriesId}, folder=$seriesFolder');

      final nfoFile = File('$seriesFolder/tvshow.nfo');
      NfoMetadata? nfo;
      if (nfoFile.existsSync()) {
        nfo = LocalNfoParser.tryParse(nfoFile);
        debugPrint('[LocalMedia][Scanner]     tvshow.nfo: ${nfo != null ? "解析成功, title=${nfo.title}" : "解析失败"}');
      } else {
        debugPrint('[LocalMedia][Scanner]     tvshow.nfo: 文件不存在');
      }

      final folderName = seriesFolder.split(Platform.pathSeparator).last;
      final title = nfo?.title ?? folderName;
      debugPrint('[LocalMedia][Scanner]     系列标题: "$title"');

      final posterPath = _findImageInDir(Directory(seriesFolder), isPoster: true);
      debugPrint('[LocalMedia][Scanner]     系列海报: ${posterPath ?? "无"}');

      series[file.seriesId!] = SeriesMetadata(
        id: file.seriesId!,
        title: title,
        folderPath: seriesFolder,
        originalTitle: nfo?.originalTitle,
        overview: nfo?.plot,
        posterPath: nfo?.thumb ?? posterPath,
        backdropPath: nfo?.fanart ??
            _findImageInDir(Directory(seriesFolder), isPoster: false),
        year: nfo?.year,
        rating: nfo?.rating,
      );
    }

    debugPrint('[LocalMedia][Scanner] --- 系列检测完成: ${series.length} 个唯一系列 ---');
    return series.values.toList();
  }

  /// Post-process: group unclassified files from multi-video folders into series.
  /// This handles folders where videos don't have SxxExx/NFO metadata but are
  /// clearly episodes of the same show based on folder grouping.
  static List<ScannedFileMetadata> _postProcessFolderGrouping(
    List<ScannedFileMetadata> files,
    List<String> rootPaths,
  ) {
    // Group unclassified files by parent folder
    final unclassified = <String, List<int>>{};
    for (var i = 0; i < files.length; i++) {
      final file = files[i];
      if (file.mediaType == 'movie' && file.seriesId == null) {
        unclassified.putIfAbsent(file.parentFolder, () => []).add(i);
      }
    }

    if (unclassified.isEmpty) {
      debugPrint('[LocalMedia][Scanner] 文件夹分组: 无未分类文件');
      return files;
    }

    debugPrint('[LocalMedia][Scanner] === 开始文件夹分组, ${unclassified.length} 个候选文件夹 ===');

    final updated = List<ScannedFileMetadata>.of(files);
    final rootPathSet = rootPaths.map((p) => p.endsWith('/') ? p : '$p/').toSet();

    for (final entry in unclassified.entries) {
      final folderPath = entry.key;
      final indices = entry.value;

      // Skip folders with only 1 file (standalone movies are fine as-is)
      if (indices.length < 2) continue;

      // Skip root paths themselves (videos directly in scan root)
      final normalizedFolder = folderPath.endsWith('/') ? folderPath : '$folderPath/';
      if (rootPathSet.any((rp) => normalizedFolder == rp)) continue;

      final folderName = folderPath.split(Platform.pathSeparator).last;
      final seriesId = LocalFileResolver.stableHash(folderPath).toString();

      debugPrint('[LocalMedia][Scanner]   文件夹分组: "$folderName" ($folderPath), ${indices.length} 个文件');

      final folderFiles = indices.map((i) => files[i]).toList();
      final assignments = _assignEpisodeNumbers(folderFiles);

      // Also scan folder for images to use as series poster
      final folderDir = Directory(folderPath);
      final seriesPoster = _findImageInDir(folderDir, isPoster: true);
      final seriesBackdrop = _findImageInDir(folderDir, isPoster: false);

      for (var j = 0; j < indices.length; j++) {
        final idx = indices[j];
        final oldFile = files[idx];
        final episodeNum = assignments[j];

        // Use series poster as fallback if individual file has no poster
        final posterPath = oldFile.posterPath ?? seriesPoster;

        updated[idx] = ScannedFileMetadata(
          filePath: oldFile.filePath,
          fileName: oldFile.fileName,
          fileSize: oldFile.fileSize,
          mtime: oldFile.mtime,
          parentFolder: oldFile.parentFolder,
          mediaType: 'series',
          title: oldFile.title ?? oldFile.fileName,
          originalTitle: oldFile.originalTitle,
          overview: oldFile.overview,
          year: oldFile.year,
          rating: oldFile.rating,
          posterPath: posterPath,
          backdropPath: oldFile.backdropPath ?? seriesBackdrop,
          seriesId: seriesId,
          seasonNumber: 1,
          episodeNumber: episodeNum,
          nfoPath: oldFile.nfoPath,
          durationMs: oldFile.durationMs,
          width: oldFile.width,
          height: oldFile.height,
        );
        debugPrint('[LocalMedia][Scanner]      -> ${oldFile.fileName}: S01E$episodeNum poster=${posterPath != null ? "有" : "无"}');
      }
    }

    debugPrint('[LocalMedia][Scanner] === 文件夹分组完成 ===');
    return updated;
  }

  /// Try to extract episode numbers from filenames. Missing numbers get
  /// auto-assigned sequentially starting from 1, skipping already-used numbers.
  static List<int> _assignEpisodeNumbers(List<ScannedFileMetadata> files) {
    final results = <int>[];
    final usedNumbers = <int>{};

    for (final file in files) {
      final nameNoExt = file.fileName.contains('.')
          ? file.fileName.substring(0, file.fileName.lastIndexOf('.'))
          : file.fileName;

      int? episodeNum;

      // Try SxxExx
      final tvMatch = RegExp(_tvEpisodePattern, caseSensitive: false).firstMatch(nameNoExt);
      if (tvMatch != null) {
        episodeNum = int.tryParse(tvMatch.group(2) ?? '');
      }

      // Try EP##
      if (episodeNum == null) {
        final epMatch = RegExp(_epPattern, caseSensitive: false).firstMatch(nameNoExt);
        if (epMatch != null) {
          episodeNum = int.tryParse(epMatch.group(1) ?? '');
        }
      }

      // Try E## (with false-positive guard)
      if (episodeNum == null) {
        final eMatch = RegExp(_ePattern, caseSensitive: false).firstMatch(nameNoExt);
        if (eMatch != null) {
          final rawNum = eMatch.group(1) ?? '';
          final num = int.tryParse(rawNum);
          if (num != null && rawNum.length < 4) {
            // _ePattern 的匹配自带前置分隔符，检查 E 紧邻的前一个字符
            //（而非分隔符之前的字符），否则 "Word.E07" 会被误杀。
            final eIndex =
                eMatch.start + eMatch.group(0)!.indexOf(RegExp(r'[Ee]'));
            final beforeE = eIndex > 0 ? nameNoExt[eIndex - 1] : '';
            if (!RegExp(r'[a-zA-Z]').hasMatch(beforeE)) {
              episodeNum = num;
            }
          }
        }
      }

      // Try Chinese episode pattern
      if (episodeNum == null) {
        final chMatch = RegExp(_chineseEpisodePattern).firstMatch(nameNoExt);
        if (chMatch != null) {
          episodeNum = int.tryParse(chMatch.group(1) ?? '');
        }
      }

      // Try bare number as whole filename
      if (episodeNum == null) {
        final clean = _cleanTitle(nameNoExt);
        final bareMatch = RegExp(_bareNumberPattern).firstMatch(clean);
        if (bareMatch != null && clean.length <= 3) {
          episodeNum = int.tryParse(bareMatch.group(1) ?? '');
        }
      }

      // Try trailing number (e.g., "Title - 01")
      if (episodeNum == null) {
        final trailingMatch = RegExp(r'[_\-\s]+(\d{1,3})$').firstMatch(nameNoExt);
        if (trailingMatch != null) {
          episodeNum = int.tryParse(trailingMatch.group(1) ?? '');
        }
      }

      results.add(episodeNum ?? -1);
      if (episodeNum != null) {
        usedNumbers.add(episodeNum);
      }
    }

    // Fill in missing episode numbers sequentially
    var nextNumber = 1;
    for (var i = 0; i < results.length; i++) {
      if (results[i] < 0) {
        while (usedNumbers.contains(nextNumber)) {
          nextNumber++;
        }
        results[i] = nextNumber;
        usedNumbers.add(nextNumber);
      }
    }

    return results;
  }

  static String? _findImage(File videoFile, {required bool isPoster}) {
    final dir = videoFile.parent;
    final basename = LocalNfoParser.basenameWithoutExtension(videoFile.path);

    // Same-name poster
    for (final ext in ['.jpg', '.png']) {
      final candidate = File('${dir.path}/$basename$ext');
      if (candidate.existsSync()) {
        debugPrint('[LocalMedia][Scanner]       _findImage(${isPoster ? "poster" : "backdrop"}): 找到同名图片 ${candidate.path.split("/").last}');
        return candidate.path;
      }
    }
    for (final ext in ['.jpg', '.png']) {
      final candidate = File('${dir.path}/$basename-poster$ext');
      if (isPoster && candidate.existsSync()) {
        debugPrint('[LocalMedia][Scanner]       _findImage(poster): 找到 poster 变体 ${candidate.path.split("/").last}');
        return candidate.path;
      }
    }

    // Generic images in directory
    final generic = _findImageInDir(dir, isPoster: isPoster);
    if (generic != null) {
      debugPrint('[LocalMedia][Scanner]       _findImage(${isPoster ? "poster" : "backdrop"}): 找到通用图片 ${generic.split("/").last}');
    }
    return generic;
  }

  static String? _findImageInDir(Directory dir, {required bool isPoster}) {
    final names = isPoster ? _imageNames : _fanartNames;
    try {
      for (final entity in dir.listSync()) {
        if (entity is File) {
          final name = entity.uri.pathSegments.last.toLowerCase();
          if (names.contains(name)) return entity.path;
        }
      }
    } catch (_) {}
    return null;
  }

  static String? _findSeriesFolder(String filePath) {
    // Walk up directories looking for the series root.
    // Strategy: walk up from the video file. If a directory contains tvshow.nfo
    // or its name doesn't match a season folder pattern, it's the series root.
    // Season folders (e.g. "Season 1") are skipped by walking up.
    var current = File(filePath).parent;
    const maxDepth = 5;
    for (var i = 0; i < maxDepth; i++) {
      final dirName = current.path.split(Platform.pathSeparator).last;
      debugPrint('[LocalMedia][Scanner]       _findSeriesFolder depth=$i: 检查 "$dirName" (${current.path})');

      // tvshow.nfo is the strongest signal
      if (File('${current.path}/tvshow.nfo').existsSync()) {
        debugPrint('[LocalMedia][Scanner]         -> 找到 tvshow.nfo, 返回: ${current.path}');
        return current.path;
      }

      // If the directory name does NOT look like a season folder (e.g. "Season 1",
      // "S01", etc.), it's the series root — whether at depth 0 (flat structure
      // like /ShowName/Episode.mp4) or depth > 0 (walked past season subdir).
      if (!RegExp(_seasonFolderPattern, caseSensitive: false).hasMatch(dirName)) {
        debugPrint('[LocalMedia][Scanner]         -> 非季文件夹, 返回: ${current.path}');
        return current.path;
      }

      // Directory name matches season pattern, walk up to parent
      current = current.parent;
    }
    debugPrint('[LocalMedia][Scanner]       _findSeriesFolder: 未找到系列文件夹 (maxDepth=$maxDepth)');
    return null;
  }

  static String _extension(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0) return '';
    return path.substring(dot);
  }

  static _ParsedFilename _parseFilename(String fileName) {
    final nameNoExt = fileName.contains('.')
        ? fileName.substring(0, fileName.lastIndexOf('.'))
        : fileName;

    debugPrint('[LocalMedia][Scanner]       _parseFilename: 原始="$fileName" -> 无扩展名="$nameNoExt"');

    // Try SxxExx pattern
    final tvMatch = RegExp(_tvEpisodePattern, caseSensitive: false).firstMatch(nameNoExt);
    if (tvMatch != null) {
      final seasonNum = int.tryParse(tvMatch.group(1) ?? '');
      final episodeNum = int.tryParse(tvMatch.group(2) ?? '');

      // The title is everything before the SxxExx match
      final titlePart = nameNoExt.substring(0, tvMatch.start).trim();
      final cleanTitle = _cleanTitle(titlePart);

      debugPrint('[LocalMedia][Scanner]         -> 匹配 SxxExx: S${seasonNum}E$episodeNum, 标题部分="$titlePart", 清理后="$cleanTitle"');
      return _ParsedFilename(
        title: cleanTitle.isNotEmpty ? cleanTitle : null,
        mediaType: 'series',
        seasonNum: seasonNum,
        episodeNum: episodeNum,
      );
    }

    // Try EP## pattern (e.g., "Show.Name.EP01")
    final epMatch = RegExp(_epPattern, caseSensitive: false).firstMatch(nameNoExt);
    if (epMatch != null) {
      final episodeNum = int.tryParse(epMatch.group(1) ?? '');
      final titlePart = nameNoExt.substring(0, epMatch.start).trim();
      final cleanTitle = _cleanTitle(titlePart);
      debugPrint('[LocalMedia][Scanner]         -> 匹配 EP##: EP$episodeNum, 标题部分="$titlePart", 清理后="$cleanTitle"');
      return _ParsedFilename(
        title: cleanTitle.isNotEmpty ? cleanTitle : null,
        mediaType: 'series',
        episodeNum: episodeNum,
      );
    }

    // Try E## pattern (e.g., "Show.Name.E01"), but exclude false positives:
    // - numbers that look like years (4 digits)
    // - preceded by a letter (would form a word)
    final eMatch = RegExp(_ePattern, caseSensitive: false).firstMatch(nameNoExt);
    if (eMatch != null) {
      final rawNum = eMatch.group(1) ?? '';
      final episodeNum = int.tryParse(rawNum);
      // Skip if number looks like a year
      if (episodeNum != null && rawNum.length < 4) {
        // _ePattern 的匹配自带前置分隔符，检查 E 紧邻的前一个字符
        //（而非分隔符之前的字符），否则 "Word.E07" 会被误杀。
        final eIndex =
            eMatch.start + eMatch.group(0)!.indexOf(RegExp(r'[Ee]'));
        final beforeE = eIndex > 0 ? nameNoExt[eIndex - 1] : '';
        // Skip if preceded by a letter (e.g., "Extended", "Edition")
        if (!RegExp(r'[a-zA-Z]').hasMatch(beforeE)) {
          final titlePart = nameNoExt.substring(0, eMatch.start).trim();
          final cleanTitle = _cleanTitle(titlePart);
          debugPrint('[LocalMedia][Scanner]         -> 匹配 E##: E$episodeNum, 标题部分="$titlePart", 清理后="$cleanTitle"');
          return _ParsedFilename(
            title: cleanTitle.isNotEmpty ? cleanTitle : null,
            mediaType: 'series',
            episodeNum: episodeNum,
          );
        }
      }
    }

    // Try Chinese episode pattern (e.g., "第01集", "第01话")
    final chMatch = RegExp(_chineseEpisodePattern).firstMatch(nameNoExt);
    if (chMatch != null) {
      final episodeNum = int.tryParse(chMatch.group(1) ?? '');
      final titlePart = nameNoExt.substring(0, chMatch.start).trim();
      final cleanTitle = _cleanTitle(titlePart);
      debugPrint('[LocalMedia][Scanner]         -> 匹配中文集数: 第$episodeNum集, 标题部分="$titlePart", 清理后="$cleanTitle"');
      return _ParsedFilename(
        title: cleanTitle.isNotEmpty ? cleanTitle : null,
        mediaType: 'series',
        episodeNum: episodeNum,
      );
    }

    // Try year extraction
    final yearMatch = RegExp(_yearPattern).firstMatch(nameNoExt);
    int? year;
    String cleanTitle = nameNoExt;

    if (yearMatch != null) {
      year = int.tryParse(yearMatch.group(1) ?? '');
      // 年份模式会连同前后分隔符一起匹配，用空格替换避免标题段粘连，
      // 否则 "Inception.2010.1080p" 清理后变成 "Inception1080p"。
      cleanTitle = nameNoExt.replaceRange(yearMatch.start, yearMatch.end, ' ');
      debugPrint('[LocalMedia][Scanner]         -> 匹配年份: $year');
    }

    cleanTitle = _cleanTitle(cleanTitle);
    debugPrint('[LocalMedia][Scanner]         -> 清理后标题="$cleanTitle"');

    // Try bare number (whole filename is just a number, e.g. "01.mkv")
    final bareMatch = RegExp(_bareNumberPattern).firstMatch(cleanTitle);
    if (bareMatch != null && cleanTitle.length <= 3) {
      final episodeNum = int.tryParse(bareMatch.group(1) ?? '');
      debugPrint('[LocalMedia][Scanner]         -> 匹配纯数字文件名: $episodeNum');
      return _ParsedFilename(
        title: null, // title will come from folder name
        mediaType: 'series',
        episodeNum: episodeNum,
      );
    }

    // Extract original title from patterns like "Chinese Title.English Title.2024"
    String? originalTitle;
    if (yearMatch != null && cleanTitle.isNotEmpty) {
      // The part after a dot before the year often contains original title info
      // This is a heuristic; NFO provides better data
    }

    return _ParsedFilename(
      title: cleanTitle.isNotEmpty ? cleanTitle : null,
      originalTitle: originalTitle,
      year: year,
      mediaType: 'movie',
    );
  }

  static String _cleanTitle(String title) {
    var result = title;

    // Replace separators with spaces
    result = result.replaceAll(RegExp(r'[._]'), ' ');

    // Remove quality tags
    for (final tag in _qualityTags) {
      final escaped = RegExp.escape(tag);
      result = result.replaceAll(
        RegExp('\\b$escaped\\b', caseSensitive: false),
        '',
      );
    }

    // Remove multiple spaces
    result = result.replaceAll(RegExp(r'\s+'), ' ').trim();

    // Remove trailing dash/space
    result = result.replaceAll(RegExp(r'[-\s]+$'), '');

    return result;
  }
}

// --- Internal types ---

class _FileEntry {
  const _FileEntry({
    required this.path,
    required this.mtime,
    required this.size,
    required this.parentFolder,
  });

  final String path;
  final int mtime;
  final int size;
  final String parentFolder;
}

class _ScanDiff {
  const _ScanDiff({
    required this.added,
    required this.changed,
    required this.deleted,
  });

  final List<_FileEntry> added;
  final List<_FileEntry> changed;
  final List<String> deleted;
}

class _ParsedFilename {
  const _ParsedFilename({
    this.title,
    this.originalTitle,
    this.year,
    this.mediaType,
    this.seasonNum,
    this.episodeNum,
  });

  final String? title;
  final String? originalTitle;
  final int? year;
  final String? mediaType;
  final int? seasonNum;
  final int? episodeNum;
}
