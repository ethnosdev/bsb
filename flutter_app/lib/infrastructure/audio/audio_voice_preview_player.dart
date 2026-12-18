import 'dart:async';
import 'dart:io';

import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/ogg_opus_to_caf.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Plays the bundled Genesis 1:1 Opus preview clips for [AudioVoice] choices.
///
/// On Apple platforms the ~7 KB asset is losslessly remuxed to `.caf` once
/// inside `<TemporaryDirectory>/bsb_voice_preview/` using [remuxOggOpusToCaf].
class AudioVoicePreviewPlayer {
  final Future<void> Function()? onBeforePlay;
  final bool _isApplePlatform;
  final Future<Directory> Function() _tempDirProvider;
  final AudioPlayer Function() _playerFactory;

  final ValueNotifier<AudioVoice?> playingVoiceNotifier =
      ValueNotifier<AudioVoice?>(null);

  AudioPlayer? _player;
  StreamSubscription<PlayerState>? _stateSub;
  final Map<AudioVoice, String> _cachedPaths = {};
  int _playGeneration = 0;
  bool _isDisposed = false;

  AudioVoicePreviewPlayer({
    this.onBeforePlay,
    bool? isApplePlatform,
    Future<Directory> Function()? tempDirProvider,
    AudioPlayer Function()? playerFactory,
  }) : _isApplePlatform =
           isApplePlatform ?? (Platform.isIOS || Platform.isMacOS),
       _tempDirProvider = tempDirProvider ?? getTemporaryDirectory,
       _playerFactory = playerFactory ?? (() => AudioPlayer());

  /// Toggles preview playback for [voice].
  ///
  /// If [voice] is currently previewing, stops it. Otherwise stops any prior
  /// preview, invokes [onBeforePlay] (to pause main playback), and plays the
  /// bundled Genesis 1:1 clip for [voice].
  Future<void> togglePreview(AudioVoice voice) async {
    if (_isDisposed) return;
    if (playingVoiceNotifier.value == voice) {
      await stop();
      return;
    }

    final generation = ++_playGeneration;
    await _stopInternal(resetNotifier: false);
    if (_isDisposed || generation != _playGeneration) return;

    playingVoiceNotifier.value = voice;
    try {
      await onBeforePlay?.call();
      if (_isDisposed || generation != _playGeneration) return;

      final filePath = await _ensurePreviewFile(voice);
      if (_isDisposed || generation != _playGeneration) return;

      final player = _ensurePlayer();
      await player.setAudioSource(
        ProgressiveAudioSource(
          Uri.file(filePath),
          options: const ProgressiveAudioSourceOptions(
            darwinAssetOptions: DarwinAssetOptions(
              preferPreciseDurationAndTiming: true,
            ),
          ),
        ),
      );
      if (_isDisposed || generation != _playGeneration) return;
      await player.play();
    } catch (_) {
      if (!_isDisposed && generation == _playGeneration) {
        playingVoiceNotifier.value = null;
      }
    }
  }

  AudioPlayer _ensurePlayer() {
    final existing = _player;
    if (existing != null) return existing;

    final player = _playerFactory();
    _player = player;
    _stateSub = player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        if (!_isDisposed) {
          playingVoiceNotifier.value = null;
        }
      }
    });
    return player;
  }

  Future<String> _ensurePreviewFile(AudioVoice voice) async {
    final cached = _cachedPaths[voice];
    if (cached != null && await File(cached).exists()) {
      return cached;
    }

    final data = await rootBundle.load(voice.sampleAssetPath);
    final oggBytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );

    final tempRoot = await _tempDirProvider();
    final previewDir = Directory(p.join(tempRoot.path, 'bsb_voice_preview'));
    await previewDir.create(recursive: true);

    final ext = _isApplePlatform ? 'caf' : 'opus';
    final outFile = File(p.join(previewDir.path, 'sample_${voice.id}.$ext'));
    final outBytes = _isApplePlatform ? remuxOggOpusToCaf(oggBytes) : oggBytes;
    await outFile.writeAsBytes(outBytes, flush: true);

    _cachedPaths[voice] = outFile.path;
    return outFile.path;
  }

  Future<void> _stopInternal({required bool resetNotifier}) async {
    if (resetNotifier && !_isDisposed) {
      playingVoiceNotifier.value = null;
    }
    final player = _player;
    if (player != null) {
      try {
        await player.stop();
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    _playGeneration++;
    await _stopInternal(resetNotifier: true);
  }

  Future<void> dispose() async {
    if (_isDisposed) return;
    _isDisposed = true;
    _playGeneration++;
    await _stateSub?.cancel();
    _stateSub = null;
    final player = _player;
    _player = null;
    if (player != null) {
      try {
        await player.stop();
      } catch (_) {}
      try {
        await player.dispose();
      } catch (_) {}
    }
    playingVoiceNotifier.dispose();
  }
}
