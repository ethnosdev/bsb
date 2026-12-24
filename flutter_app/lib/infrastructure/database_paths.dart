import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

@visibleForTesting
const MethodChannel databaseStorageChannel = MethodChannel(
  'dev.ethnos.bsb/database_storage',
);

/// Resolves the platform-native databases directory matching historical
/// `sqflite` paths so existing `user_annotations.db` files open in place:
/// - Android: `applicationContext.getDatabasePath(...).parentFile` (`databases/`)
/// - iOS / macOS: `NSDocumentDirectory` (`getApplicationDocumentsDirectory()`)
/// - Other desktop (Linux / Windows): `getApplicationSupportDirectory()`
///
/// On Android, fails fast with [StateError] if the native channel fails or
/// returns an empty path—never silently falls back to `app_flutter/` or
/// `files/`, which would hide/split existing user data.
Future<String> resolveDatabasesPath({bool? isAndroid, bool? isApple}) async {
  final android = isAndroid ?? (!kIsWeb && Platform.isAndroid);
  if (android) {
    try {
      final path = await databaseStorageChannel.invokeMethod<String>(
        'getDatabasesPath',
      );
      if (path == null || path.trim().isEmpty) {
        throw StateError('Android getDatabasesPath returned an empty path.');
      }
      return path;
    } on PlatformException catch (e) {
      throw StateError(
        'Failed to resolve Android databases path (${e.code}): ${e.message}',
      );
    } on MissingPluginException catch (e) {
      throw StateError(
        'Android database storage channel is not registered: $e',
      );
    }
  }

  final apple = isApple ?? (!kIsWeb && (Platform.isIOS || Platform.isMacOS));
  if (apple) {
    return (await getApplicationDocumentsDirectory()).path;
  }

  return (await getApplicationSupportDirectory()).path;
}
