import "dart:io";

import "package:entoli_files/ios_backup.dart";
import "package:entoli_files/ios_file_handoff.dart";
import "package:entoli_core/model/backup_handoff.dart" show backupFileTypes;
import "package:flutter_test/flutter_test.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// What the share sheet was handed, read while it was up.
  late List<String> shared;
  late bool sheetSends;

  setUp(() {
    shared = [];
    sheetSends = true;
    messenger.setMockMethodCallHandler(IosFileHandoff.channel, (call) async {
      expect(call.method, "export");
      final path = (call.arguments as Map)["path"] as String;
      shared.add(await File(path).readAsString());
      return sheetSends;
    });
  });

  tearDown(
    () => messenger.setMockMethodCallHandler(IosFileHandoff.channel, null),
  );

  Future<(bool, String)> save() async {
    late String written;
    final saved = await const IosBackup().save("chat.zip", (path) async {
      written = path;
      await File(path).writeAsString("the chat");
    }, types: backupFileTypes);
    return (saved, written);
  }

  test("hands the written file to the share sheet, then deletes it", () async {
    final (saved, path) = await save();

    expect(saved, isTrue);
    expect(shared, ["the chat"]);
    expect(path, endsWith("/chat.zip"));
    expect(File(path).parent.existsSync(), isFalse);
  });

  test("a dismissed sheet is a cancel, and still leaves nothing", () async {
    sheetSends = false;
    final (saved, path) = await save();

    expect(saved, isFalse);
    expect(File(path).parent.existsSync(), isFalse);
  });
}
