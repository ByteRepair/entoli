import "package:agent_chat/providers.dart";
import "package:entoli_core/model/offline_project.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

/// A built-in project's chats kept of a paired device.
void main() {
  final kept = OfflineProject("desk", "byte-repair").name;

  test("have the agents and skills the built-in has here", () {
    final builtIn = PromptLibrary(const []);
    final container = ProviderContainer(
      overrides: [
        promptLibraryProvider.overrideWith2(
          (project) => PromptLibraryNotifier(
            project,
            project == "byte-repair" ? builtIn : null,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    expect(container.read(promptLibraryProvider(kept)), same(builtIn));
  });

  test("wait for its setup here", () {
    final container = ProviderContainer(
      overrides: [
        setupCompleteProvider("byte-repair").overrideWithValue(false),
      ],
    );
    addTearDown(container.dispose);

    expect(container.read(setupCompleteProvider(kept)), isFalse);
  });
}
