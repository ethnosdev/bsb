import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_url_resolver.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AudioUrlResolver', () {
    const resolver = AudioUrlResolver();

    test('generates expected Kokoro Opus audio URLs per voice', () {
      expect(
        resolver.getChapterUrl(AudioVoice.female, 1, 1),
        'https://bsb.ethnos.dev/audio/afbella/01_GEN_001.opus',
      );
      expect(
        resolver.getChapterUrl(AudioVoice.male, 1, 50),
        'https://bsb.ethnos.dev/audio/amliam/01_GEN_050.opus',
      );
      expect(
        resolver.getChapterUrl(AudioVoice.male, 13, 1),
        'https://bsb.ethnos.dev/audio/amliam/13_1CH_001.opus',
      );
      expect(
        resolver.getChapterUrl(AudioVoice.female, 19, 119),
        'https://bsb.ethnos.dev/audio/afbella/19_PSA_119.opus',
      );
      expect(
        resolver.getChapterUrl(AudioVoice.female, 56, 1),
        'https://bsb.ethnos.dev/audio/afbella/56_TIT_001.opus',
      );
      expect(
        resolver.getChapterUrl(AudioVoice.male, 66, 22),
        'https://bsb.ethnos.dev/audio/amliam/66_REV_022.opus',
      );
    });

    test('generates canonical stems, remote, and platform-specific local filenames', () {
      expect(bookIdToAbbreviationMap.length, 66);
      expect(bookIdToAbbreviationMap[56], 'TIT');
      expect(resolver.getChapterStem(1, 1), '01_GEN_001');
      expect(resolver.getChapterStem(13, 1), '13_1CH_001');
      expect(resolver.getChapterStem(56, 3), '56_TIT_003');

      expect(resolver.getRemoteChapterFileName(1, 1), '01_GEN_001.opus');
      expect(
        resolver.getLocalChapterFileName(1, 1, isApplePlatform: false),
        '01_GEN_001.opus',
      );
      expect(
        resolver.getLocalChapterFileName(1, 1, isApplePlatform: true),
        '01_GEN_001.caf',
      );
      expect(
        () => resolver.getChapterStem(99, 1),
        throwsArgumentError,
      );
    });

    test('supports custom base URL', () {
      const customResolver = AudioUrlResolver(
        baseUrl: 'https://mycustomserver.com/bsb_audio',
      );
      expect(
        customResolver.getChapterUrl(AudioVoice.female, 40, 5),
        'https://mycustomserver.com/bsb_audio/afbella/40_MAT_005.opus',
      );
    });

    test('formats chapter title', () {
      expect(resolver.getChapterTitle(1, 1), 'Genesis 1');
      expect(resolver.getChapterTitle(19, 23), 'Psalm 23');
      expect(resolver.getChapterTitle(66, 22), 'Revelation 22');
    });

    test('calculates next chapter correctly within book and across books', () {
      expect(resolver.getNextChapter(1, 1), (1, 2));
      expect(resolver.getNextChapter(1, 49), (1, 50));
      expect(resolver.getNextChapter(1, 50), (2, 1));
      expect(resolver.getNextChapter(39, 4), (40, 1));
      expect(resolver.getNextChapter(66, 22), isNull);
    });

    test(
      'calculates previous chapter correctly within book and across books',
      () {
        expect(resolver.getPreviousChapter(1, 1), isNull);
        expect(resolver.getPreviousChapter(1, 2), (1, 1));
        expect(resolver.getPreviousChapter(2, 1), (1, 50));
        expect(resolver.getPreviousChapter(40, 1), (39, 4));
      },
    );
  });
}
