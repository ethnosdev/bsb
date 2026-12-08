import 'dart:io';

import 'package:database_builder/database_builder.dart';
import 'package:path/path.dart' as p;

const String _defaultBaseUrl = 'https://bsb.ethnos.dev/audio/hays/';
const String _defaultOutputPath = 'audio_timings/hays_sizes.tsv';

const Set<String> _allowedContentTypes = {
  'audio/mpeg',
  'audio/mp3',
  'application/octet-stream',
};

Future<void> main(List<String> args) async {
  String? localDir;
  var baseUrl = _defaultBaseUrl;
  var outputPath = _defaultOutputPath;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--local-dir':
        if (i + 1 >= args.length) {
          stderr.writeln('Missing value for --local-dir');
          exit(64);
        }
        localDir = args[++i];
      case '--base-url':
        if (i + 1 >= args.length) {
          stderr.writeln('Missing value for --base-url');
          exit(64);
        }
        baseUrl = args[++i];
      case '--output':
        if (i + 1 >= args.length) {
          stderr.writeln('Missing value for --output');
          exit(64);
        }
        outputPath = args[++i];
      case '--help':
      case '-h':
        stdout.writeln(
          'Usage: dart run bin/fetch_hays_audio_sizes.dart '
          '[--local-dir <path>] [--base-url <url>] [--output <path>]',
        );
        return;
      default:
        stderr.writeln('Unknown argument: ${args[i]}');
        exit(64);
    }
  }

  final chapters = <(int bookChapter, String filename)>[];
  for (var bookId = 1; bookId <= 66; bookId++) {
    final prefix = bookIdToAudioPrefix[bookId];
    final chapterCount = bookIdToChapterCountMap[bookId];
    if (prefix == null || chapterCount == null) {
      stderr.writeln('Missing metadata for book $bookId');
      exit(1);
    }
    for (var chapter = 1; chapter <= chapterCount; chapter++) {
      final paddedChapter = chapter.toString().padLeft(3, '0');
      chapters.add((bookId * 1000 + chapter, '${prefix}_$paddedChapter.mp3'));
    }
  }

  if (chapters.length != 1189) {
    stderr.writeln('Expected 1189 chapters, generated ${chapters.length}');
    exit(1);
  }

  final results = <int, int>{};
  final errors = <String>[];

  if (localDir != null) {
    final dir = Directory(localDir);
    if (!await dir.exists()) {
      stderr.writeln('Local directory does not exist: $localDir');
      exit(1);
    }
    final filesByName = <String, File>{};
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File) {
        filesByName[p.basename(entity.path)] = entity;
      }
    }
    for (final (bookChapter, filename) in chapters) {
      final file = filesByName[filename];
      if (file == null) {
        errors.add('$filename: missing in $localDir');
        continue;
      }
      final length = await file.length();
      if (length <= 0) {
        errors.add('$filename: invalid file size $length');
        continue;
      }
      results[bookChapter] = length;
    }
  } else {
    final cleanBase = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..maxConnectionsPerHost = 8;

    try {
      const concurrency = 8;
      var index = 0;
      var completed = 0;

      Future<void> worker() async {
        while (true) {
          final current = index++;
          if (current >= chapters.length) break;
          final (bookChapter, filename) = chapters[current];
          final uri = Uri.parse('$cleanBase$filename');
          try {
            final request = await client.headUrl(uri);
            request.followRedirects = false;
            final response = await request.close();
            await response.drain<void>();

            if (response.statusCode != HttpStatus.ok) {
              errors.add('$filename: HTTP ${response.statusCode}');
              continue;
            }

            final contentType = response.headers.contentType?.mimeType
                .toLowerCase();
            if (contentType == null ||
                !_allowedContentTypes.contains(contentType)) {
              errors.add('$filename: unexpected Content-Type "$contentType"');
              continue;
            }

            final contentLength = response.contentLength;
            if (contentLength <= 0) {
              errors.add(
                '$filename: missing or invalid Content-Length ($contentLength)',
              );
              continue;
            }

            results[bookChapter] = contentLength;
          } catch (e) {
            errors.add('$filename: $e');
          } finally {
            completed++;
            if (completed % 100 == 0 || completed == chapters.length) {
              stdout.writeln('Checked $completed / ${chapters.length}...');
            }
          }
        }
      }

      await Future.wait(List.generate(concurrency, (_) => worker()));
    } finally {
      client.close(force: true);
    }
  }

  if (errors.isNotEmpty) {
    stderr.writeln('Failed with ${errors.length} error(s):');
    for (final error in errors.take(25)) {
      stderr.writeln('  - $error');
    }
    if (errors.length > 25) {
      stderr.writeln('  ...and ${errors.length - 25} more');
    }
    exit(1);
  }

  final sortedKeys = results.keys.toList()..sort();
  if (sortedKeys.length != 1189) {
    stderr.writeln(
      'Expected 1189 size entries, got ${sortedKeys.length}',
    );
    exit(1);
  }

  final outFile = File(outputPath);
  await outFile.parent.create(recursive: true);
  final buffer = StringBuffer();
  for (final key in sortedKeys) {
    buffer.writeln('$key\t${results[key]}');
  }
  await outFile.writeAsString(buffer.toString());
  stdout.writeln('Wrote ${sortedKeys.length} entries to $outputPath');
}
