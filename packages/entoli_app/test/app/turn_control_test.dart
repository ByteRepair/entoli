import "package:entoli_app/app/controller_turn_sender.dart";
import "package:entoli_core/model/turn_sender.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

/// The controllers' turn control, as `main` binds it.
final _turns = Provider(ChatControllerTurnControl.new);

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  test("a chat nobody has open, with only its sub-agents at work, is idle: "
      "its stop leaves them running", () async {
    final id = (await app.repo.createChat()).state.id;
    app.backend.runningTurns.value = {id};
    final turns = app.container.read(_turns);

    expect(turns.statusOf(id), TurnStatus.idle);
    expect(await turns.stop(id), isFalse);
    expect(app.backend.aborted, isEmpty);
  });
}
