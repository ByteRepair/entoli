import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/assistant_view.dart";
import "package:entoli_core/model/project.dart";

import "../../providers.dart";
import "../selection.dart";
import "../voice/voice_dock.dart";

/// Opens a new chat on Android's assistant gesture; both the startup read and
/// the stream are needed, and selecting the project is what places the chat.
class IncomingAssistant extends ConsumerStatefulWidget {
  const IncomingAssistant({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<IncomingAssistant> createState() => _IncomingAssistantState();
}

class _IncomingAssistantState extends ConsumerState<IncomingAssistant> {
  StreamSubscription<void>? _launches;

  /// One claim at a time: the two routes in can both fire for one gesture, and
  /// a launch taken twice is two empty chats; it covers the claim, not [_open].
  var _claiming = false;

  @override
  void initState() {
    super.initState();
    _launches = ref
        .read(assistantLaunchProvider)
        .launched
        .listen((_) => _open());
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  @override
  void dispose() {
    _launches?.cancel();
    super.dispose();
  }

  Future<void> _open() async {
    if (_claiming) return;
    _claiming = true;
    final launched = await ref.read(assistantLaunchProvider).take();
    _claiming = false;
    if (!launched || !mounted) return;

    final settings = ref.read(appSettingsProvider);
    // Resolved rather than taken as read: the project it names may have been
    // deleted, and selecting that would make the chat recreate the directory.
    final projects = await ref.read(projectListProvider.future);
    if (!mounted) return;
    selectProject(
      ref,
      localProject(projectOrDefault(settings.assistantProject, projects)),
    );
    switch (settings.assistantView) {
      // Voice mode asks about its models first, landing on settings if missing.
      case AssistantView.voice:
        await startVoiceChat(context, ref);
      case AssistantView.chat:
        openNewChat(context, ref);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
