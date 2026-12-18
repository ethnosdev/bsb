import 'package:bsb/infrastructure/audio/audio_models.dart';
import 'package:bsb/infrastructure/audio/audio_voice_preview_player.dart';
import 'package:bsb/ui/audio/audio_voice_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakePreviewPlayer extends AudioVoicePreviewPlayer {
  final List<AudioVoice> toggledVoices = [];
  int stopCalls = 0;

  @override
  Future<void> togglePreview(AudioVoice voice) async {
    toggledVoices.add(voice);
    if (playingVoiceNotifier.value == voice) {
      playingVoiceNotifier.value = null;
    } else {
      playingVoiceNotifier.value = voice;
    }
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    playingVoiceNotifier.value = null;
  }
}

void main() {
  group('AudioVoicePicker', () {
    testWidgets(
      'first-play dialog toggles preview, requires selection, and supports cancel',
      (tester) async {
        final preview = _FakePreviewPlayer();
        AudioVoice? result = AudioVoice.female;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    result = await showFirstPlayVoiceDialog(
                      context,
                      previewPlayer: preview,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.text('Choose Audio Voice'), findsOneWidget);
        expect(find.text('Female'), findsOneWidget);
        expect(find.text('Male'), findsOneWidget);

        // Confirm disabled until a voice is selected.
        final confirmBtn = tester.widget<TextButton>(
          find.byKey(const ValueKey('voice_confirm_button')),
        );
        expect(confirmBtn.onPressed, isNull);

        // Preview Female toggles icon and notifies fake player.
        await tester.tap(find.byKey(const ValueKey('voice_preview_afbella')));
        await tester.pump();
        expect(preview.toggledVoices, [AudioVoice.female]);
        expect(find.byIcon(Icons.stop_circle_outlined), findsOneWidget);

        // Cancel returns null and stops preview.
        await tester.tap(find.byKey(const ValueKey('voice_cancel_button')));
        await tester.pumpAndSettle();
        expect(result, isNull);
        expect(preview.stopCalls, greaterThanOrEqualTo(1));
      },
    );

    testWidgets('first-play dialog returns selected voice on confirm', (
      tester,
    ) async {
      final preview = _FakePreviewPlayer();
      AudioVoice? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showFirstPlayVoiceDialog(
                    context,
                    previewPlayer: preview,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('voice_option_amliam')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('voice_confirm_button')));
      await tester.pumpAndSettle();

      expect(result, AudioVoice.male);
    });

    testWidgets('voice picker sheet reports selected voice and stops preview', (
      tester,
    ) async {
      final preview = _FakePreviewPlayer();
      AudioVoice? picked;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showVoicePickerSheet(
                  context,
                  currentVoice: AudioVoice.female,
                  previewPlayer: preview,
                  onSelected: (v) => picked = v,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('voice_preview_amliam')));
      await tester.pump();
      expect(preview.toggledVoices, [AudioVoice.male]);

      await tester.tap(find.byKey(const ValueKey('voice_option_amliam')));
      await tester.pumpAndSettle();

      expect(picked, AudioVoice.male);
      expect(preview.stopCalls, greaterThanOrEqualTo(1));
    });
  });
}
