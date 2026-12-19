import 'dart:io';
import 'dart:convert';

import 'package:bsb/infrastructure/playlist_models.dart';
import 'package:bsb/infrastructure/reference.dart';
import 'package:bsb/ui/playlists/playlist_share_handler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Playlist Sharing & URL Compression', () {
    test('encodes playlist to bsb:// URL and decodes accurately', () {
      final original = Playlist(
        id: 'p-share-1',
        title: 'Passion Week',
        items: [
          PlaylistItem.reference(
            id: 'item-1',
            reference: Reference(
              bookId: 42, // Luke
              chapter: 23,
              verse: 50,
              endChapter: 24,
              endVerse: 12,
            ),
            orderIndex: 0,
          ),
          PlaylistItem.note(
            id: 'item-2',
            text: 'Notice the reaction of the disciples.',
            orderIndex: 1,
          ),
          PlaylistItem.reference(
            id: 'item-3',
            reference: Reference(
              bookId: 43,
              chapter: 20,
              verse: 1,
              endVerse: 18,
            ),
            orderIndex: 2,
          ),
        ],
      );

      final url = PlaylistShareHandler.encodePlaylistToUrl(original);
      expect(url, startsWith('bsb://playlist?data='));

      final decoded = PlaylistShareHandler.decodePlaylistFromUrl(url);
      expect(decoded, isNotNull);
      expect(decoded!.id, original.id);
      expect(decoded.title, original.title);
      expect(decoded.items.length, 3);
      expect(decoded.items[0].reference?.toString(), 'Luke 23:50–24:12');
      expect(
        decoded.items[1].noteText,
        'Notice the reaction of the disciples.',
      );
      expect(decoded.items[2].reference?.toString(), 'John 20:1–18');
    });

    test('decodes direct JSON fallback', () {
      final original = Playlist(
        id: 'p-json',
        title: 'Simple Study',
        items: [
          PlaylistItem.note(id: 'n1', text: 'Simple note', orderIndex: 0),
        ],
      );

      final jsonStr = original.toJson();
      final decoded = PlaylistShareHandler.decodePlaylistFromUrl(jsonStr);
      expect(decoded, isNotNull);
      expect(decoded!.title, 'Simple Study');
      expect(decoded.items.first.noteText, 'Simple note');
    });

    test('returns null on invalid input', () {
      expect(PlaylistShareHandler.decodePlaylistFromUrl(''), isNull);
      expect(PlaylistShareHandler.decodePlaylistFromUrl('{}'), isNull);
      expect(
        PlaylistShareHandler.decodePlaylistFromUrl('not a playlist'),
        isNull,
      );
      expect(
        PlaylistShareHandler.decodePlaylistFromUrl(
          'bsb://playlist?data=invalid',
        ),
        isNull,
      );

      // Zlib bomb (2 MB zeros compresses to ~2 KB)
      final bomb = zlib.encode(Uint8List(2 * 1024 * 1024));
      final bombUrl = 'bsb://playlist?data=${base64Url.encode(bomb)}';
      expect(PlaylistShareHandler.decodePlaylistFromUrl(bombUrl), isNull);
    });

    test('decodes playlist from instructional text message', () {
      final original = Playlist(
        id: 'p-inst-1',
        title: 'Faith and Works',
        items: [
          PlaylistItem.note(
            id: 'n1',
            text: 'James 2 reflection',
            orderIndex: 0,
          ),
        ],
      );
      final code = PlaylistShareHandler.encodePlaylistToUrl(original);
      final message =
          'BSB Playlist: ${original.title}\n'
          'To import in the BSB app, copy this message and select "Import from Clipboard" in the Playlists menu:\n'
          '$code';

      final decoded = PlaylistShareHandler.decodePlaylistFromUrl(message);
      expect(decoded, isNotNull);
      expect(decoded!.title, 'Faith and Works');
      expect(decoded.items.first.noteText, 'James 2 reflection');
    });
  });

  group('PlaylistShareHandler content:// & URI error handling', () {
    const channel = MethodChannel('dev.ethnos.bsb/content_uri');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    Widget wrapHandler(
      Future<void> Function(BuildContext context) onPressed,
    ) {
      return MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => onPressed(context),
              child: const Text('Trigger'),
            ),
          ),
        ),
      );
    }

    testWidgets(
      'handleFileUri reads valid content:// JSON via MethodChannel and shows import dialog',
      (tester) async {
        final playlist = Playlist(
          id: 'p-content-1',
          title: 'Shared Content Playlist',
          items: [
            PlaylistItem.note(
              id: 'n1',
              text: 'Hello from content URI',
              orderIndex: 0,
            ),
          ],
        );
        final bytes = Uint8List.fromList(utf8.encode(playlist.toJson()));

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
              if (call.method == 'readContentUri') {
                return bytes;
              }
              return null;
            });

        final handler = PlaylistShareHandler();
        await tester.pumpWidget(
          wrapHandler(
            (ctx) => handler.handleFileUri(
              ctx,
              Uri.parse('content://com.example/test.bsbplaylist'),
            ),
          ),
        );

        await tester.tap(find.text('Trigger'));
        await tester.pumpAndSettle();

        expect(find.text('Import Playlist'), findsOneWidget);
        expect(find.text('Shared Content Playlist'), findsOneWidget);
      },
    );

    testWidgets(
      'handleFileUri shows Import Failed dialog on FILE_TOO_LARGE',
      (tester) async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
              throw PlatformException(
                code: 'FILE_TOO_LARGE',
                message: 'Too large',
              );
            });

        final handler = PlaylistShareHandler();
        await tester.pumpWidget(
          wrapHandler(
            (ctx) => handler.handleFileUri(
              ctx,
              Uri.parse('content://com.example/big.bsbplaylist'),
            ),
          ),
        );

        await tester.tap(find.text('Trigger'));
        await tester.pumpAndSettle();

        expect(find.text('Import Failed'), findsOneWidget);
        expect(
          find.text('This playlist file is too large to import (max 2 MB).'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'handleFileUri shows Import Failed dialog on IO_ERROR',
      (tester) async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
              throw PlatformException(
                code: 'IO_ERROR',
                message: 'Unable to read stream',
              );
            });

        final handler = PlaylistShareHandler();
        await tester.pumpWidget(
          wrapHandler(
            (ctx) => handler.handleFileUri(
              ctx,
              Uri.parse('content://com.example/broken.bsbplaylist'),
            ),
          ),
        );

        await tester.tap(find.text('Trigger'));
        await tester.pumpAndSettle();

        expect(find.text('Import Failed'), findsOneWidget);
        expect(find.text('Unable to read stream'), findsOneWidget);
      },
    );

    testWidgets(
      'handlePlaylistUri shows Import Failed dialog for corrupt URL data',
      (tester) async {
        final handler = PlaylistShareHandler();
        await tester.pumpWidget(
          wrapHandler(
            (ctx) => handler.handlePlaylistUri(
              ctx,
              Uri.parse('bsb://playlist?data=corrupt'),
            ),
          ),
        );

        await tester.tap(find.text('Trigger'));
        await tester.pumpAndSettle();

        expect(find.text('Import Failed'), findsOneWidget);
        expect(
          find.text('This link does not contain a valid BSB playlist.'),
          findsOneWidget,
        );
      },
    );
  });
}
