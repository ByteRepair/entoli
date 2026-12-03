import "package:entoli_files/desktop_file_handoff.dart";
import "package:entoli_files/linux_file_handoff.dart";
import "package:flutter_test/flutter_test.dart";

/// The file manager as a bus a test controls: what it was asked to show is
/// kept, and it says no where [failWith] is set.
class FakeFileManagerBus implements FileManagerBus {
  final shown = <Uri>[];
  Object? failWith;

  @override
  Future<void> showFolders(List<Uri> folders) async {
    final failure = failWith;
    if (failure != null) throw failure;
    shown.addAll(folders);
  }
}

/// The desktop's launch, kept rather than opened: [opens] is whether
/// anything on the machine would have.
class FakeLaunch {
  final launched = <Uri>[];
  var opens = true;

  Future<bool> call(Uri file) async {
    launched.add(file);
    return opens;
  }
}

void main() {
  late FakeFileManagerBus bus;
  late FakeLaunch launch;
  late LinuxFileHandoff handoff;

  setUp(() {
    bus = FakeFileManagerBus();
    launch = FakeLaunch();
    handoff = LinuxFileHandoff(bus: bus, launch: launch.call);
  });

  test("a folder is the file manager's to show, not a launch's", () async {
    await handoff.reveal("/home/u/workspace");

    expect(bus.shown, [Uri.directory("/home/u/workspace")]);
    expect(launch.launched, isEmpty);
  });

  test("where the bus says no, the folder is launched instead", () async {
    bus.failWith = Exception("ServiceUnknown");

    await handoff.reveal("/home/u/workspace");

    expect(launch.launched, [Uri.file("/home/u/workspace")]);
  });

  test("a launch nothing takes says so, without the path", () async {
    bus.failWith = Exception("ServiceUnknown");
    launch.opens = false;

    await expectLater(
      handoff.reveal("/home/u/secret"),
      throwsA(
        isA<NothingOpens>().having(
          (e) => e.toString(),
          "message",
          isNot(contains("secret")),
        ),
      ),
    );
  });

  test("a file is launched, the bus being for folders", () async {
    await handoff.open("/home/u/workspace/notes.pdf");

    expect(launch.launched, [Uri.file("/home/u/workspace/notes.pdf")]);
    expect(bus.shown, isEmpty);
  });
}
