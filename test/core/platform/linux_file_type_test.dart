import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "package:agent_chat/core/platform/linux_file_type.dart";

void main() {
  const mime = "application/vnd.byterepair.entoli-chat";
  late Directory root;
  late String dataHome;
  late String configHome;
  late List<String> ran;

  /// The exit code a program run gets, by program; 0 where unnamed.
  late Map<String, int> exits;

  setUp(() {
    root = Directory.systemTemp.createTempSync("file_type_");
    dataHome = p.join(root.path, "share");
    configHome = p.join(root.path, "config");
    ran = [];
    exits = {};
    File(
        p.join(
          root.path,
          "AppDir/usr/share/mime/packages/"
          "io.byterepair.entoli.xml",
        ),
      )
      ..createSync(recursive: true)
      ..writeAsStringSync("<mime-info/>");
  });
  tearDown(() => root.deleteSync(recursive: true));

  LinuxFileType fileType({String appImage = "/apps/entoli.AppImage"}) =>
      LinuxFileType(
        appImage: appImage,
        appDir: p.join(root.path, "AppDir"),
        dataHome: dataHome,
        configHome: configHome,
        run: (program, arguments) async {
          ran.add([program, ...arguments].join(" "));
          return ProcessResult(0, exits[program] ?? 0, "", "");
        },
      );

  File entry() => File(p.join(dataHome, "applications", LinuxFileType.entryId));

  test(
    "installs the type and a hidden entry that runs the image, as default",
    () async {
      await fileType().register();

      expect(
        File(
          p.join(dataHome, "mime/packages/io.byterepair.entoli.xml"),
        ).readAsStringSync(),
        "<mime-info/>",
      );
      final text = entry().readAsStringSync();
      expect(text, contains('Exec="/apps/entoli.AppImage" %u'));
      expect(text, contains("MimeType=$mime;"));
      expect(text, contains("NoDisplay=true"));
      expect(ran, [
        "update-mime-database ${p.join(dataHome, "mime")}",
        "update-desktop-database ${p.join(dataHome, "applications")}",
        "xdg-mime default ${LinuxFileType.entryId} $mime",
      ]);
    },
  );

  test("a second start changes nothing, and a default chosen stays", () async {
    await fileType().register();
    File(p.join(configHome, "mimeapps.list"))
      ..createSync(recursive: true)
      ..writeAsStringSync(
        "[Added Associations]\n$mime=a.desktop;\n"
        "[Default Applications]\n$mime=org.gnome.FileRoller.desktop\n",
      );
    ran.clear();

    await fileType().register();

    expect(ran, isEmpty);
  });

  test("an association that is not a default does not count as one", () async {
    File(p.join(configHome, "mimeapps.list"))
      ..createSync(recursive: true)
      ..writeAsStringSync("[Added Associations]\n$mime=a.desktop;\n");

    await fileType().register();

    expect(ran.last, "xdg-mime default ${LinuxFileType.entryId} $mime");
  });

  test("a refresh that fails is tried again at the next start", () async {
    exits["update-desktop-database"] = 1;
    await fileType().register();
    expect(entry().existsSync(), isFalse);

    exits.clear();
    ran.clear();
    await fileType().register();

    expect(entry().existsSync(), isTrue);
    expect(ran, contains(startsWith("update-desktop-database")));
  });

  test("a path the launcher would read into is escaped", () async {
    await fileType(appImage: r'/apps/a "b" $c 100%.AppImage').register();

    expect(
      entry().readAsStringSync(),
      contains(r'Exec="/apps/a \\"b\\" \\$c 100%%.AppImage" %u'),
    );
  });
}
