import 'package:bsb/infrastructure/database_paths.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(databaseStorageChannel, null);
  });

  test('returns Android native databases path from method channel', () async {
    const expectedPath = '/data/user/0/dev.ethnos.bsb/databases';
    MethodCall? captured;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(databaseStorageChannel, (call) async {
          captured = call;
          return expectedPath;
        });

    final result = await resolveDatabasesPath(isAndroid: true);
    expect(result, equals(expectedPath));
    expect(captured?.method, equals('getDatabasesPath'));
  });

  test('throws StateError when Android channel returns null', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(databaseStorageChannel, (_) async => null);

    await expectLater(
      resolveDatabasesPath(isAndroid: true),
      throwsA(isA<StateError>()),
    );
  });

  test('throws StateError when Android channel returns empty or whitespace', () async {
    for (final bad in ['', '   ', '\n\t']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(databaseStorageChannel, (_) async => bad);

      await expectLater(
        resolveDatabasesPath(isAndroid: true),
        throwsA(isA<StateError>()),
      );
    }
  });

  test('throws StateError on PlatformException without falling back', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(databaseStorageChannel, (_) async {
          throw PlatformException(
            code: 'STORAGE_ERROR',
            message: 'Unable to resolve Android databases directory.',
          );
        });

    await expectLater(
      resolveDatabasesPath(isAndroid: true),
      throwsA(isA<StateError>()),
    );
  });

  test('throws StateError on MissingPluginException without falling back', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(databaseStorageChannel, (_) async {
          throw MissingPluginException('Channel not registered');
        });

    await expectLater(
      resolveDatabasesPath(isAndroid: true),
      throwsA(isA<StateError>()),
    );
  });
}
