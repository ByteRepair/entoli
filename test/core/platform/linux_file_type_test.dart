import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "package:agent_chat/core/platform/linux_file_type.dart";

void main() {
  late Directory root;
  late String appDir;
  late String dataHome;
  late List<String> ran;

  /// What `xdg-mime query default` answers.
  var current = "";

  setUp(() {
    root = Directory.systemTemp.createTempSync("file_type_");
    appDir = p.join(root.path, "AppDir");
    dataHome = p.join(root.path, "share");
    ran = [];
    current = "";
    File(p.join(appDir, "usr/share/mime/packages/io.byterepair.entoli.xml"))
      ..createSync(recursive: true)
      ..writeAsStringSync("<mime-info/>");
    File(p.join(appDir, "usr/share/applications/io.byterepair.entoli.desktop"))
      ..createSync(recursive: true)
      ..writeAsStringSync("[Desktop Entry]\nName=Entoli\nExec=agent_chat %u");
  });
  tearDown(() => root.deleteSync(recursive: true));

  LinuxFileType fileType() => LinuxFileType(
    appImage: "/apps/my entoli.AppImage",
    appDir: appDir,
    dataHome: dataHome,
    run: (program, arguments) async {
      ran.add([program, ...arguments].join(" "));
      final query = arguments.firstOrNull == "query";
      return ProcessResult(0, 0, query ? current : "", "");
    },
  );

  test(
    "installs the type and an entry that runs the image, as default",
    () async {
      await fileType().register();

      expect(
        File(
          p.join(dataHome, "mime/packages/io.byterepair.entoli.xml"),
        ).readAsStringSync(),
        "<mime-info/>",
      );
      final entry = File(
        p.join(dataHome, "applications/io.byterepair.entoli.desktop"),
      ).readAsStringSync();
      expect(entry, contains('Exec="/apps/my entoli.AppImage" %u'));
      expect(entry, contains("NoDisplay=true"));
      expect(ran, [
        "update-mime-database ${p.join(dataHome, "mime")}",
        "update-desktop-database ${p.join(dataHome, "applications")}",
        "xdg-mime query default application/vnd.byterepair.entoli-chat",
        "xdg-mime default io.byterepair.entoli.desktop "
            "application/vnd.byterepair.entoli-chat",
      ]);
    },
  );

  test("a second start changes nothing, and a default chosen stays", () async {
    await fileType().register();
    ran.clear();
    current = "org.gnome.FileRoller.desktop\n";

    await fileType().register();

    expect(ran, [
      "xdg-mime query default application/vnd.byterepair.entoli-chat",
    ]);
  });
}
