import 'package:bsb/ui/home/book_chooser.dart';
import 'package:bsb/ui/home/chapter_chooser.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget createTestApp(Widget child) {
  return MaterialApp(
    theme: ThemeData.light(useMaterial3: true),
    home: Scaffold(body: child),
  );
}

void main() {
  group('BookChooser Responsive Book Names Tests', () {
    testWidgets('shows abbreviated book names on narrow screens (< 800)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(600, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        createTestApp(BookChooser(onSelected: (_, _, [_]) {})),
      );
      await tester.pumpAndSettle();

      // Should find abbreviated names
      expect(find.text('Gen'), findsOneWidget);
      expect(find.text('Exo'), findsOneWidget);
      expect(find.text('Deut'), findsOneWidget);
      expect(find.text('1Sam'), findsOneWidget);
      expect(find.text('1Co'), findsOneWidget);
      expect(find.text('1Th'), findsOneWidget);
      expect(find.text('Rev'), findsOneWidget);

      // Should NOT find full names
      expect(find.text('Genesis'), findsNothing);
      expect(find.text('Exodus'), findsNothing);
      expect(find.text('Deuteronomy'), findsNothing);
      expect(find.text('1 Samuel'), findsNothing);
      expect(find.text('1 Corinthians'), findsNothing);
      expect(find.text('1 Thessalonians'), findsNothing);
      expect(find.text('Revelation'), findsNothing);
    });

    testWidgets('shows full book names on wide screens (>= 800)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        createTestApp(BookChooser(onSelected: (_, _, [_]) {})),
      );
      await tester.pumpAndSettle();

      // Should find full names
      expect(find.text('Genesis'), findsOneWidget);
      expect(find.text('Exodus'), findsOneWidget);
      expect(find.text('Deuteronomy'), findsOneWidget);
      expect(find.text('1 Samuel'), findsOneWidget);
      expect(find.text('1 Corinthians'), findsOneWidget);
      expect(find.text('1 Thessalonians'), findsOneWidget);
      expect(find.text('Revelation'), findsOneWidget);
      expect(find.text('Psalms'), findsOneWidget);
      expect(find.text('Psalm'), findsNothing);

      // Should NOT find abbreviated names
      expect(find.text('Gen'), findsNothing);
      expect(find.text('Exo'), findsNothing);
      expect(find.text('Deut'), findsNothing);
      expect(find.text('1Sam'), findsNothing);
      expect(find.text('1Co'), findsNothing);
      expect(find.text('1Th'), findsNothing);
      expect(find.text('Rev'), findsNothing);
    });

    testWidgets(
      'dynamically updates book names when screen size changes across 800 breakpoint',
      (tester) async {
        tester.view.physicalSize = const Size(600, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          createTestApp(BookChooser(onSelected: (_, _, [_]) {})),
        );
        await tester.pumpAndSettle();

        // Initially narrow (< 800): abbreviations
        expect(find.text('Gen'), findsOneWidget);
        expect(find.text('Genesis'), findsNothing);

        // Resize to wide screen (>= 800)
        tester.view.physicalSize = const Size(900, 800);
        await tester.pumpAndSettle();

        // Now wide: full names
        expect(find.text('Genesis'), findsOneWidget);
        expect(find.text('Gen'), findsNothing);

        // Resize back to narrow (< 800)
        tester.view.physicalSize = const Size(700, 800);
        await tester.pumpAndSettle();

        expect(find.text('Gen'), findsOneWidget);
        expect(find.text('Genesis'), findsNothing);
      },
    );

    testWidgets('respects custom wideScreenBreakpoint', (tester) async {
      // Screen width is 700. With breakpoint 750, it should still be abbreviated.
      tester.view.physicalSize = const Size(700, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        createTestApp(
          BookChooser(wideScreenBreakpoint: 750, onSelected: (_, _, [_]) {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Gen'), findsOneWidget);
      expect(find.text('Genesis'), findsNothing);

      // Screen width is 550. With breakpoint 500, it should use full names.
      await tester.pumpWidget(
        createTestApp(
          BookChooser(wideScreenBreakpoint: 500, onSelected: (_, _, [_]) {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Genesis'), findsOneWidget);
      expect(find.text('Gen'), findsNothing);
    });

    testWidgets('tapping a single-chapter book directly selects chapter 1', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      int? selectedBookId;
      int? selectedChapter;

      await tester.pumpWidget(
        createTestApp(
          BookChooser(
            onSelected: (bookId, chapter, [section]) {
              selectedBookId = bookId;
              selectedChapter = chapter;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Obadiah (book 31) has 1 chapter
      await tester.tap(find.text('Obadiah'));
      await tester.pumpAndSettle();

      expect(selectedBookId, equals(31));
      expect(selectedChapter, equals(1));
      expect(find.byType(ChapterChooser), findsNothing);
    });

    testWidgets('tapping a multi-chapter book opens ChapterChooser', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        createTestApp(BookChooser(onSelected: (_, _, [_]) {})),
      );
      await tester.pumpAndSettle();

      // Genesis has 50 chapters
      await tester.tap(find.text('Genesis'));
      await tester.pumpAndSettle();

      expect(find.byType(ChapterChooser), findsOneWidget);
    });

    testWidgets('swiping up selects chapter 1 directly', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      int? selectedBookId;
      int? selectedChapter;

      await tester.pumpWidget(
        createTestApp(
          BookChooser(
            onSelected: (bookId, chapter, [section]) {
              selectedBookId = bookId;
              selectedChapter = chapter;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Swipe up on Exodus (book 2)
      await tester.fling(find.text('Exodus'), const Offset(0, -300), 1000);
      await tester.pumpAndSettle();

      expect(selectedBookId, equals(2));
      expect(selectedChapter, equals(1));
    });

    testWidgets('swiping down selects last chapter directly', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      int? selectedBookId;
      int? selectedChapter;

      await tester.pumpWidget(
        createTestApp(
          BookChooser(
            onSelected: (bookId, chapter, [section]) {
              selectedBookId = bookId;
              selectedChapter = chapter;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Swipe down on Exodus (book 2, 40 chapters)
      await tester.fling(find.text('Exodus'), const Offset(0, 300), 1000);
      await tester.pumpAndSettle();

      expect(selectedBookId, equals(2));
      expect(selectedChapter, equals(40));
    });

    testWidgets(
      'uses subtle outlineVariant border in light and dark modes',
      (tester) async {
        final lightTheme = ThemeData.light(useMaterial3: true);
        await tester.pumpWidget(
          MaterialApp(
            theme: lightTheme,
            home: Scaffold(body: BookChooser(onSelected: (_, _, [_]) {})),
          ),
        );
        await tester.pumpAndSettle();

        // Find Container of first BookItem
        final containerFinder = find.descendant(
          of: find.byType(BookItem).first,
          matching: find.byType(Container),
        );
        final containerWidget = tester.widget<Container>(containerFinder);
        final boxDecoration = containerWidget.decoration as BoxDecoration;
        final border = boxDecoration.border as Border;

        expect(border.top.color, equals(lightTheme.colorScheme.outlineVariant));

        // Now switch to dark mode
        final darkTheme = ThemeData.dark(useMaterial3: true);
        await tester.pumpWidget(
          MaterialApp(
            theme: darkTheme,
            home: Scaffold(body: BookChooser(onSelected: (_, _, [_]) {})),
          ),
        );
        await tester.pumpAndSettle();

        final darkContainerFinder = find.descendant(
          of: find.byType(BookItem).first,
          matching: find.byType(Container),
        );
        final darkContainerWidget = tester.widget<Container>(
          darkContainerFinder,
        );
        final darkBoxDecoration =
            darkContainerWidget.decoration as BoxDecoration;
        final darkBorder = darkBoxDecoration.border as Border;

        expect(darkBorder.top.color, equals(darkTheme.colorScheme.outlineVariant));
      },
    );
  });

  group('BookChooser Popup and Drag Tests', () {
    void setNarrowScreen(WidgetTester tester) {
      tester.view.physicalSize = const Size(600, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }

    testWidgets(
      'tapping and holding on a book displays a popup of the full book name',
      (tester) async {
        setNarrowScreen(tester);
        await tester.pumpWidget(
          createTestApp(BookChooser(onSelected: (_, _, [_]) {})),
        );
        await tester.pumpAndSettle();

        // Initially no popup
        expect(find.byKey(const ValueKey('book_chooser_popup')), findsNothing);

        // Touch down on 'Gen'
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('Gen')),
        );
        await tester.pump();

        // Popup should not appear immediately on touch down
        expect(find.byKey(const ValueKey('book_chooser_popup')), findsNothing);

        // Hold past the 300ms threshold
        await tester.pump(const Duration(milliseconds: 300));

        // Popup should appear with "Genesis"
        final popupFinder = find.byKey(const ValueKey('book_chooser_popup'));
        expect(popupFinder, findsOneWidget);
        expect(
          find.descendant(of: popupFinder, matching: find.text('Genesis')),
          findsOneWidget,
        );

        // Release
        await gesture.up();
        await tester.pumpAndSettle();

        // Popup disappears
        expect(find.byKey(const ValueKey('book_chooser_popup')), findsNothing);
      },
    );

    testWidgets('displays full book name for Psalms', (tester) async {
      setNarrowScreen(tester);
      await tester.pumpWidget(
        createTestApp(BookChooser(onSelected: (_, _, [_]) {})),
      );
      await tester.pumpAndSettle();

      // Touch and hold 'Psa' -> popup "Psalms"
      final gesturePsa = await tester.startGesture(
        tester.getCenter(find.text('Psa')),
      );
      await tester.pump(const Duration(milliseconds: 300));

      final popupFinder = find.byKey(const ValueKey('book_chooser_popup'));
      expect(popupFinder, findsOneWidget);
      expect(
        find.descendant(of: popupFinder, matching: find.text('Psalms')),
        findsOneWidget,
      );

      await gesturePsa.up();
      await tester.pumpAndSettle();
    });

    testWidgets('displays full book name for Song of Solomon', (tester) async {
      setNarrowScreen(tester);
      await tester.pumpWidget(
        createTestApp(BookChooser(onSelected: (_, _, [_]) {})),
      );
      await tester.pumpAndSettle();

      // Touch and hold 'Song' -> popup "Song of Solomon"
      final gestureSong = await tester.startGesture(
        tester.getCenter(find.text('Song')),
      );
      await tester.pump(const Duration(milliseconds: 300));

      final popupFinder = find.byKey(const ValueKey('book_chooser_popup'));
      expect(popupFinder, findsOneWidget);
      expect(
        find.descendant(
          of: popupFinder,
          matching: find.text('Song of Solomon'),
        ),
        findsOneWidget,
      );

      await gestureSong.up();
      await tester.pumpAndSettle();
    });

    testWidgets(
      'dragging across books updates popup and selects book on release',
      (tester) async {
        setNarrowScreen(tester);

        await tester.pumpWidget(
          createTestApp(BookChooser(onSelected: (_, _, [_]) {})),
        );
        await tester.pumpAndSettle();

        // Start gesture on 'Gen' and hold to activate scrubbing
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('Gen')),
        );
        await tester.pump(const Duration(milliseconds: 300));

        final popupFinder = find.byKey(const ValueKey('book_chooser_popup'));
        expect(
          find.descendant(of: popupFinder, matching: find.text('Genesis')),
          findsOneWidget,
        );

        // Drag to 'Exo'
        await gesture.moveTo(tester.getCenter(find.text('Exo')));
        await tester.pump();

        expect(
          find.descendant(of: popupFinder, matching: find.text('Exodus')),
          findsOneWidget,
        );

        // Drag to 'Lev'
        await gesture.moveTo(tester.getCenter(find.text('Lev')));
        await tester.pump();

        expect(
          find.descendant(of: popupFinder, matching: find.text('Leviticus')),
          findsOneWidget,
        );

        // Release over 'Lev'
        await gesture.up();
        await tester.pumpAndSettle();

        // Popup dismissed and ChapterChooser opened for Leviticus (bookId 3)
        expect(find.byKey(const ValueKey('book_chooser_popup')), findsNothing);
        expect(find.byType(ChapterChooser), findsOneWidget);
      },
    );

    testWidgets('highlighted tile uses primary color theme', (tester) async {
      setNarrowScreen(tester);
      final theme = ThemeData.light(useMaterial3: true);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(body: BookChooser(onSelected: (_, _, [_]) {})),
        ),
      );
      await tester.pumpAndSettle();

      // Touch down on 'Gen'
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Gen')),
      );
      await tester.pump();

      // First BookItem should be highlighted with theme.colorScheme.primary
      final bookItems = tester.widgetList<BookItem>(find.byType(BookItem));
      expect(bookItems.first.isHighlighted, isTrue);

      final materialFinder = find.descendant(
        of: find.byType(BookItem).first,
        matching: find.byType(Material),
      );
      final materialWidget = tester.widget<Material>(materialFinder);
      expect(materialWidget.color, equals(theme.colorScheme.primary));

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('dragging outside grid dismisses popup without selecting', (
      tester,
    ) async {
      setNarrowScreen(tester);
      int? selectedBookId;

      await tester.pumpWidget(
        createTestApp(
          BookChooser(
            onSelected: (bookId, chapter, [section]) {
              selectedBookId = bookId;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Touch and hold on 'Gen'
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Gen')),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('book_chooser_popup')), findsOneWidget);

      // Drag far off to the left/top
      await gesture.moveTo(const Offset(-80, -80));
      await tester.pump();

      // Popup dismissed
      expect(find.byKey(const ValueKey('book_chooser_popup')), findsNothing);

      // Release outside
      await gesture.up();
      await tester.pumpAndSettle();

      // No book was selected
      expect(selectedBookId, isNull);
      expect(find.byType(ChapterChooser), findsNothing);
    });

    testWidgets(
      'displays popup above the chosen book even for top row over the AppBar',
      (tester) async {
        setNarrowScreen(tester);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(useMaterial3: true),
            home: Scaffold(
              appBar: AppBar(title: const Text('Choose a Book')),
              body: BookChooser(onSelected: (_, _, [_]) {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Touch and hold on 'Gen' in row 0
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('Gen')),
        );
        await tester.pump(const Duration(milliseconds: 300));

        final popupFinder = find.byKey(const ValueKey('book_chooser_popup'));
        expect(popupFinder, findsOneWidget);
        expect(
          find.descendant(of: popupFinder, matching: find.text('Genesis')),
          findsOneWidget,
        );

        final tileRect = tester.getRect(find.text('Gen'));
        final popupRect = tester.getRect(popupFinder);

        // The popup bottom must be above the tile top (floating over the AppBar)
        expect(popupRect.bottom, lessThan(tileRect.top));

        // The popup top should be within the AppBar area (less than kToolbarHeight)
        expect(popupRect.top, lessThan(kToolbarHeight));

        await gesture.up();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'vertical swipe does not show popup or highlight neighbor tiles',
      (tester) async {
        setNarrowScreen(tester);
        int? selectedBookId;
        int? selectedChapter;

        await tester.pumpWidget(
          createTestApp(
            BookChooser(
              onSelected: (bookId, chapter, [section]) {
                selectedBookId = bookId;
                selectedChapter = chapter;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Start on 'Josh' (row 1, book 6) and drag quickly up into 'Gen' (row 0, book 1)
        final start = tester.getCenter(find.text('Josh'));
        final neighbor = tester.getCenter(find.text('Gen'));
        final gesture = await tester.startGesture(start);
        await tester.pump();
        expect(find.byKey(const ValueKey('book_chooser_popup')), findsNothing);

        await gesture.moveTo(
          neighbor,
          timeStamp: const Duration(milliseconds: 50),
        );
        await tester.pump();

        // Neither popup nor neighbor highlight should appear
        expect(find.byKey(const ValueKey('book_chooser_popup')), findsNothing);
        final genItem = tester.widget<BookItem>(
          find.ancestor(
            of: find.text('Gen'),
            matching: find.byType(BookItem),
          ),
        );
        expect(genItem.isHighlighted, isFalse);

        await gesture.up(timeStamp: const Duration(milliseconds: 60));
        await tester.pumpAndSettle();

        expect(selectedBookId, equals(6));
        expect(selectedChapter, equals(1));
      },
    );

    testWidgets(
      'moving past touch slop before 300ms cancels popup and slide-off cancels selection',
      (tester) async {
        setNarrowScreen(tester);
        int? selectedBookId;

        await tester.pumpWidget(
          createTestApp(
            BookChooser(
              onSelected: (bookId, chapter, [section]) {
                selectedBookId = bookId;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Start on 'Gen' and move sideways to 'Exo' before 300ms
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('Gen')),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await gesture.moveTo(tester.getCenter(find.text('Exo')));
        // Wait well past 300ms total hold time
        await tester.pump(const Duration(milliseconds: 400));

        // Popup must never appear and neighbor must not highlight
        expect(find.byKey(const ValueKey('book_chooser_popup')), findsNothing);
        final exoItem = tester.widget<BookItem>(
          find.ancestor(
            of: find.text('Exo'),
            matching: find.byType(BookItem),
          ),
        );
        expect(exoItem.isHighlighted, isFalse);

        // Release after slow horizontal slide -> cancelled (no book selected)
        await gesture.up();
        await tester.pumpAndSettle();

        expect(selectedBookId, isNull);
        expect(find.byType(ChapterChooser), findsNothing);
      },
    );

    testWidgets(
      'wide screens do not show popup or activate scrubbing on long press',
      (tester) async {
        tester.view.physicalSize = const Size(900, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        int? selectedBookId;

        await tester.pumpWidget(
          createTestApp(
            BookChooser(
              onSelected: (bookId, chapter, [section]) {
                selectedBookId = bookId;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(
          tester.getCenter(find.text('Genesis')),
        );
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byKey(const ValueKey('book_chooser_popup')), findsNothing);

        // Drag onto Exodus -> should NOT highlight Exodus or open it on release
        await gesture.moveTo(tester.getCenter(find.text('Exodus')));
        await tester.pump();

        expect(find.byKey(const ValueKey('book_chooser_popup')), findsNothing);
        final exodusItem = tester.widget<BookItem>(
          find.ancestor(
            of: find.text('Exodus'),
            matching: find.byType(BookItem),
          ),
        );
        expect(exodusItem.isHighlighted, isFalse);

        await gesture.up();
        await tester.pumpAndSettle();

        expect(selectedBookId, isNull);
        expect(find.byType(ChapterChooser), findsNothing);
      },
    );

    testWidgets(
      'triggers haptic selectionClick when long-press scrubbing activates',
      (tester) async {
        setNarrowScreen(tester);
        final hapticCalls = <String?>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              hapticCalls.add(call.arguments as String?);
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        await tester.pumpWidget(
          createTestApp(BookChooser(onSelected: (_, _, [_]) {})),
        );
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(
          tester.getCenter(find.text('Gen')),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(hapticCalls, isEmpty);

        await tester.pump(const Duration(milliseconds: 100));
        expect(hapticCalls, equals(['HapticFeedbackType.selectionClick']));

        await gesture.up();
        await tester.pumpAndSettle();
      },
    );
  });
}
