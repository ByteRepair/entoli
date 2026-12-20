import "package:entoli_core/agent/desktop_classifier.dart";
import "package:entoli_core/agent/permission_classifier.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:flutter_test/flutter_test.dart";

import "builtin_fakes.dart";

void main() {
  test("adds the desktop's rules to the agent's own, and runs an action only "
      "on allow", () async {
    final client = FakeLlmClient([
      for (final verdict in ["ask", "allow", "ask", "deny", "sandbox"])
        [saidOnly(verdict)],
    ]);
    await LlmClassifier(
      client: client,
      model: "judge",
    ).classify("bash", "{}", workspace: "/tmp");
    final desktop = DesktopClassifier(client: client, model: "judge");
    const click = CephalonRequest("click left", realPointer: false);
    expect(
      [for (var i = 0; i < 4; i++) await desktop.allows(click, null)],
      [true, false, false, false],
    );

    final own = client.sent.first.first.text;
    final added = client.sent.last.first.text;
    expect(added, startsWith(own));
    expect(added.length, greaterThan(own.length));
  });
}
