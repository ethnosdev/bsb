import 'package:bsb/infrastructure/audio/audio_url_resolver.dart';
import 'package:database_builder/database_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AudioUrlResolver', () {
    const resolver = AudioUrlResolver();

    test('generates expected Barry Hays audio URLs', () {
      expect(
        resolver.getChapterUrl(1, 1),
        'https://bsb.ethnos.dev/audio/hays/BSB_01_Gen_001.mp3',
      );
      expect(
        resolver.getChapterUrl(1, 50),
        'https://bsb.ethnos.dev/audio/hays/BSB_01_Gen_050.mp3',
      );
      expect(
        resolver.getChapterUrl(19, 119),
        'https://bsb.ethnos.dev/audio/hays/BSB_19_Psa_119.mp3',
      );
      expect(
        resolver.getChapterUrl(56, 1),
        'https://bsb.ethnos.dev/audio/hays/BSB_56_Tts_001.mp3',
      );
      expect(
        resolver.getChapterUrl(66, 22),
        'https://bsb.ethnos.dev/audio/hays/BSB_66_Rev_022.mp3',
      );
    });

    test('generates canonical filenames and shares bookIdToAudioPrefix', () {
      expect(bookIdToAudioPrefix.length, 66);
      expect(bookIdToAudioPrefix[56], 'BSB_56_Tts');
      expect(resolver.getChapterFileName(1, 1), 'BSB_01_Gen_001.mp3');
      expect(resolver.getChapterFileName(19, 119), 'BSB_19_Psa_119.mp3');
      expect(resolver.getChapterFileName(56, 3), 'BSB_56_Tts_003.mp3');
      expect(
        () => resolver.getChapterFileName(99, 1),
        throwsArgumentError,
      );
    });

    test('supports custom base URL', () {
      const customResolver = AudioUrlResolver(
        baseUrl: 'https://mycustomserver.com/bsb_audio',
      );
      expect(
        customResolver.getChapterUrl(40, 5),
        'https://mycustomserver.com/bsb_audio/BSB_40_Mat_005.mp3',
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
