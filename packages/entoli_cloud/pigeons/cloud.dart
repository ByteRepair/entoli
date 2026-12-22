// CloudKit's half of the cloud board, on iOS and macOS; both ends are generated
// by `tool/prepare.sh`. See lib/AGENTS.md.

// ignore_for_file: not_initialized_non_nullable_instance_field

import "package:pigeon/pigeon.dart";

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: "entoli_cloud",
    dartOut: "lib/src/cloud_contract.g.dart",
    swiftOut:
        "darwin/entoli_cloud/Sources/entoli_cloud/Contract/CloudContract.g.swift",
  ),
)
@HostApi()
abstract class NativeCloudBoard {
  /// Whether this build is signed for CloudKit. Calling anything else where
  /// it is not ends the app.
  bool isSupported();

  /// Starts listening for changes other devices make.
  void listen();

  @async
  Map<String, String> read();

  @async
  void post(String name, String text);

  @async
  void takeDown(List<String> names);
}

@FlutterApi()
abstract class NativeCloudBoardEvents {
  /// Answers once the change has been acted on, which a suspended app is
  /// kept awake for.
  @async
  void changed();
}
