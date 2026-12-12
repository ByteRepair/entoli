import "package:entoli_app/entoli_app.dart";

/// The model host's entry point. Here rather than in the package because the
/// macOS engine finds an entry point by name in the app's root library. See
/// "The model host" in macos/AGENTS.md.
@pragma("vm:entry-point")
void modelHostMain(List<String> arguments) =>
    const EntoliApp().runModelHost(arguments);

void main() => const EntoliApp().run();
