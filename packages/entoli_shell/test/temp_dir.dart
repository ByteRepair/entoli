import "dart:io";

import "package:flutter_test/flutter_test.dart";

Directory tempDir([String prefix = "entoli_shell_test_"]) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}
