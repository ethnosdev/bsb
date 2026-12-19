import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_voice_preview_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;

class _FakePreviewAudioPlayer implements AudioPlayer {
  final StreamController<PlayerState> _stateController =
      StreamController<PlayerState>.broadcast();

  AudioSource? lastSource;
  int setSourceCalls = 0;
  int playCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;
  Completer<void>? setSourceGate;

  @override
  Stream<PlayerState> get playerStateStream => _stateController.stream;

  void emitState(PlayerState state) {
    if (!_stateController.isClosed) {
      _stateController.add(state);
    }
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    setSourceCalls++;
    lastSource = audioSource;
    if (setSourceGate != null) {
      await setSourceGate!.future;
    }
    return const Duration(seconds: 2);
  }

  @override
  Future<void> play() async {
    playCalls++;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await _stateController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('voice_preview_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'togglePreview invokes onBeforePlay, writes .opus on Android, and caches file',
    () async {
      final fakePlayer = _FakePreviewAudioPlayer();
      var beforePlayCalls = 0;
      final preview = AudioVoicePreviewPlayer(
        isApplePlatform: false,
        tempDirProvider: () async => tempDir,
        playerFactory: () => fakePlayer,
        onBeforePlay: () async {
          beforePlayCalls++;
        },
      );
      addTearDown(preview.dispose);

      await preview.togglePreview(AudioVoice.female);

      expect(beforePlayCalls, 1);
      expect(preview.playingVoiceNotifier.value, AudioVoice.female);
      expect(fakePlayer.setSourceCalls, 1);
      expect(fakePlayer.playCalls, 1);

      final expectedPath = p.join(
        tempDir.path,
        'bsb_voice_preview',
        'sample_${AudioVoice.female.id}.opus',
      );
      final cachedFile = File(expectedPath);
      expect(cachedFile.existsSync(), isTrue);
      final firstModified = cachedFile.lastModifiedSync();

      // Stopping and re-toggling reuses the cached file
      await preview.togglePreview(AudioVoice.female);
      expect(preview.playingVoiceNotifier.value, isNull);
      expect(fakePlayer.stopCalls, 1);

      await preview.togglePreview(AudioVoice.female);
      expect(preview.playingVoiceNotifier.value, AudioVoice.female);
      expect(cachedFile.lastModifiedSync(), firstModified);
      expect(beforePlayCalls, 2);
    },
  );

  test('togglePreview writes remuxed .caf header on Apple platforms', () async {
    final fakePlayer = _FakePreviewAudioPlayer();
    final preview = AudioVoicePreviewPlayer(
      isApplePlatform: true,
      tempDirProvider: () async => tempDir,
      playerFactory: () => fakePlayer,
    );
    addTearDown(preview.dispose);

    await preview.togglePreview(AudioVoice.male);

    final outFile = File(
      p.join(
        tempDir.path,
        'bsb_voice_preview',
        'sample_${AudioVoice.male.id}.caf',
      ),
    );
    expect(outFile.existsSync(), isTrue);
    final bytes = await outFile.readAsBytes();
    expect(ascii.decode(bytes.sublist(0, 4)), 'caff');
  });

  test('rapidly switching preview voices cancels earlier generation', () async {
    final fakePlayer = _FakePreviewAudioPlayer();
    final enteredFirst = Completer<void>();
    final gate = Completer<void>();
    var firstCall = true;
    final preview = AudioVoicePreviewPlayer(
      isApplePlatform: false,
      tempDirProvider: () async => tempDir,
      playerFactory: () => fakePlayer,
      onBeforePlay: () async {
        if (firstCall) {
          firstCall = false;
          enteredFirst.complete();
          await gate.future;
        }
      },
    );
    addTearDown(preview.dispose);

    final f1 = preview.togglePreview(AudioVoice.female);
    await enteredFirst.future;
    final f2 = preview.togglePreview(AudioVoice.male);
    await f2;
    expect(preview.playingVoiceNotifier.value, AudioVoice.male);
    expect(fakePlayer.playCalls, 1);

    gate.complete();
    await f1;
    expect(preview.playingVoiceNotifier.value, AudioVoice.male);
    expect(fakePlayer.playCalls, 1);
  });

  test('ProcessingState.completed resets playingVoiceNotifier to null', () async {
    final fakePlayer = _FakePreviewAudioPlayer();
    final preview = AudioVoicePreviewPlayer(
      isApplePlatform: false,
      tempDirProvider: () async => tempDir,
      playerFactory: () => fakePlayer,
    );
    addTearDown(preview.dispose);

    await preview.togglePreview(AudioVoice.female);
    expect(preview.playingVoiceNotifier.value, AudioVoice.female);

    fakePlayer.emitState(PlayerState(false, ProcessingState.completed));
    await Future<void>.delayed(Duration.zero);
    expect(preview.playingVoiceNotifier.value, isNull);
  });

  test('dispose stops and disposes player and makes later calls safe no-ops', () async {
    final fakePlayer = _FakePreviewAudioPlayer();
    final preview = AudioVoicePreviewPlayer(
      isApplePlatform: false,
      tempDirProvider: () async => tempDir,
      playerFactory: () => fakePlayer,
    );

    await preview.togglePreview(AudioVoice.female);
    await preview.dispose();

    expect(fakePlayer.stopCalls, greaterThanOrEqualTo(1));
    expect(fakePlayer.disposeCalls, 1);

    // Later calls are safe no-ops
    await preview.togglePreview(AudioVoice.male);
    await preview.stop();
    await preview.dispose();
    expect(fakePlayer.disposeCalls, 1);
  });
}
