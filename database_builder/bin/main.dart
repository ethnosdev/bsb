import 'package:database_builder/src/create_database.dart';

Future<void> main(List<String> arguments) async {
  final syncAsset = arguments.contains('--sync-asset');
  await createDatabase(
    syncAssetPath: syncAsset ? '../flutter_app/assets/database/database.db' : null,
  );
}
