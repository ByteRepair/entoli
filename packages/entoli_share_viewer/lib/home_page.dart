import "dart:typed_data";

import "package:entoli_core/model/chat_share.dart" show chatFileExtension;
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";

/// Where a chat file comes into the page from. An interface so the page
/// runs in a test, where there is no browser to choose with.
abstract interface class ChatFiles {
  /// Opens a chooser; [chosen] has the file's bytes, if one is chosen.
  void choose(void Function(Uint8List bytes) chosen);

  /// [dropped] has the bytes of every file dropped on the page; with none,
  /// a drop is only kept from navigating away.
  void listen(void Function(Uint8List bytes)? dropped);
}

/// The page with no chat to read: a chat exported from Entoli, chosen or
/// dropped, to read here.
class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.files,
    required this.onChosen,
    this.problem,
  });

  final ChatFiles files;
  final void Function(Uint8List bytes) onChosen;

  /// Why the last file did not open, where it did not.
  final String? problem;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text("Entoli", style: theme.textTheme.displaySmall),
                const SizedBox(height: 16),
                Text(
                  context.tr(
                    "Read a chat someone exported from Entoli. Choose its "
                    ".{chatFileExtension} file, or drop it anywhere on this "
                    "page. It is opened here, in your browser, and sent "
                    "nowhere.",
                    {"chatFileExtension": chatFileExtension},
                  ),
                  style: theme.textTheme.bodyLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: () => files.choose(onChosen),
                  icon: const Icon(Icons.file_open_outlined),
                  label: Text(context.tr("Choose a chat file")),
                ),
                if (problem case final problem?) ...[
                  const SizedBox(height: 16),
                  Text(
                    context.tr(problem),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
