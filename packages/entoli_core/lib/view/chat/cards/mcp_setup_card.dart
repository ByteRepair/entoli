import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../model/cards/mcp_setup.dart";
import "../../../transcript/host.dart";
import "../../translation.dart";
import "../activity/card.dart" show handOffOf;
import "card_frame.dart";
import "card_renderer.dart";

class McpSetupRenderer extends CardRenderer<McpSetup> {
  const McpSetupRenderer() : super(McpSetup.kindName, McpSetup.from);

  @override
  Widget build(BuildContext context, McpSetup data, String chatId) =>
      McpSetupCard(data, chatId: chatId);
}

/// The values an MCP server the agent added still needs, typed by the user
/// straight into the secret store of the device the chat runs on, and its
/// sign-in.
class McpSetupCard extends ConsumerStatefulWidget {
  const McpSetupCard(this.setup, {super.key, required this.chatId});

  final McpSetup setup;
  final String chatId;

  @override
  ConsumerState<McpSetupCard> createState() => _McpSetupCardState();
}

class _McpSetupCardState extends ConsumerState<McpSetupCard> {
  late Future<McpSetupState> _state = _read();

  /// What is left to do once this card did something on a paired device,
  /// which cannot be read back from here.
  McpSetupHere? _there;

  final _fields = <String, TextEditingController>{};

  TranscriptHost get _host => ref.read(transcriptHostProvider);

  Future<McpSetupState> _read() => _host.mcpSetup(widget.chatId, widget.setup);

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  TextEditingController _field(String name) =>
      _fields.putIfAbsent(name, TextEditingController.new);

  /// [action], its [McpSetupError] said in the user's words.
  Future<void> _attempt(Future<void> Function() action) {
    final tr = context.tr.transcript;
    return handOffOf(context).attempt(() async {
      try {
        await action();
      } on McpSetupError catch (e) {
        throw switch (e.failure) {
          McpSetupFailure.notKept => tr.mcpSetUpNotKept,
          McpSetupFailure.gone => tr.mcpSetUpGone,
        };
      }
    });
  }

  Future<void> _save(List<String> names) => _attempt(() async {
    final values = {
      for (final name in names)
        if (_field(name).text.isNotEmpty) name: _field(name).text,
    };
    final signIn = await _host.saveMcpSetup(
      widget.chatId,
      widget.setup,
      values,
    );
    _done(
      McpSetupHere(
        unset: [
          for (final name in names)
            if (!values.containsKey(name)) name,
        ],
        signIn: signIn,
      ),
    );
  });

  Future<void> _signIn() => _attempt(() async {
    await _host.signInMcp(widget.chatId, widget.setup);
    _done(const McpSetupHere(unset: [], signIn: false));
  });

  /// Read again; [left] is what a chat on a paired device has left, which
  /// [McpSetupThere] cannot say.
  void _done(McpSetupHere left) {
    if (!mounted) return;
    setState(() {
      _there = left;
      _state = _read();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final tr = context.tr.transcript;
    final name = widget.setup.name;
    return CardFrame(
      child: FutureBuilder(
        future: _state,
        builder: (context, snapshot) {
          McpSetupHere there() =>
              _there ??
              McpSetupHere(
                unset: widget.setup.fields,
                signIn: widget.setup.signIn,
              );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tr.mcpSetUp(server: name),
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              switch (snapshot.data) {
                null => const SizedBox.shrink(),
                McpSetupGone() => Text(tr.mcpSetUpGone, style: muted),
                McpSetupAway() => Text(tr.mcpSetUpAway, style: muted),
                final McpSetupHere here => _left(here, muted),
                McpSetupThere() => _left(there(), muted),
              },
            ],
          );
        },
      ),
    );
  }

  Widget _left(McpSetupHere left, TextStyle? muted) => left.done
      ? Text(context.tr.transcript.mcpSetUpDone(server: widget.setup.name))
      : _form(left, muted);

  Widget _form(McpSetupHere left, TextStyle? muted) {
    final tr = context.tr.transcript;
    final names = left.unset;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (names.isNotEmpty) ...[
          Text(tr.mcpSetUpNote, style: muted),
          const SizedBox(height: 8),
          for (final (i, name) in names.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                controller: _field(name),
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(labelText: name, isDense: true),
                textInputAction: i == names.length - 1
                    ? TextInputAction.done
                    : TextInputAction.next,
                onSubmitted: i == names.length - 1 ? (_) => _save(names) : null,
              ),
            ),
        ] else if (left.signIn)
          Text(tr.mcpSignInNeeded(server: widget.setup.name), style: muted),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (names.isNotEmpty)
              FilledButton(
                onPressed: () => _save(names),
                child: Text(context.tr.common.save),
              )
            else
              FilledButton(
                onPressed: () => _signIn(),
                child: Text(tr.mcpSignIn),
              ),
          ],
        ),
      ],
    );
  }
}
