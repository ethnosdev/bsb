import 'dart:async';
import 'dart:io';

import 'package:bsb/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('StartupErrorApp shows generic message for unknown error', (
    tester,
  ) async {
    await tester.pumpWidget(
      StartupErrorApp(
        error: StateError('boom'),
        onRetry: () async {},
      ),
    );

    expect(find.text('Unable to Start BSB'), findsOneWidget);
    expect(
      find.text('Unable to load the Bible database. Please try again.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('startup_retry_button')), findsOneWidget);
  });

  testWidgets('StartupErrorApp shows storage message for POSIX ENOSPC', (
    tester,
  ) async {
    await tester.pumpWidget(
      StartupErrorApp(
        error: const FileSystemException(
          'write failed',
          '',
          OSError('No space left on device', 28),
        ),
        onRetry: () async {},
      ),
    );

    expect(
      find.text(
        'Not enough storage space to set up the Bible database. Please free up at least 70 MB of storage and try again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'tapping retry invokes onRetry and updates message if retry fails again',
    (tester) async {
      final completer = Completer<void>();
      var retryCalls = 0;

      await tester.pumpWidget(
        StartupErrorApp(
          error: StateError('initial failure'),
          onRetry: () {
            retryCalls++;
            return completer.future;
          },
        ),
      );

      final retryButton = find.byKey(const ValueKey('startup_retry_button'));
      await tester.tap(retryButton);
      await tester.pump();

      expect(retryCalls, 1);
      expect(tester.widget<FilledButton>(retryButton).onPressed, isNull);

      completer.completeError(
        const FileSystemException(
          'No space left on device',
          '',
          OSError('No space left on device', 28),
        ),
      );
      await tester.pump();

      expect(tester.widget<FilledButton>(retryButton).onPressed, isNotNull);
      expect(
        find.text(
          'Not enough storage space to set up the Bible database. Please free up at least 70 MB of storage and try again.',
        ),
        findsOneWidget,
      );
    },
  );
}
