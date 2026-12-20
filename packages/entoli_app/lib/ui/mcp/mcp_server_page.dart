import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/agent/mcp/mcp_prompts.dart" show mcpPromptCommand;
import "package:entoli_core/agent/mcp/protocol/mcp_protocols.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/discard_guard.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/settings/mcp_server_draft.dart";
import "../../app/settings/mcp_servers.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../core/platform/form_factor.dart";
import "../widgets/environment_section.dart";
import "../widgets/section_header.dart";

/// Opens [server]'s page at [at]'s level, or a new server's where it is null.
Future<void> openMcpServer(
  BuildContext context,
  ScopeAddress at,
  McpServerConfig? server,
) => openDrawer(context, (_) => McpServerPage(at: at, server: server));

/// One MCP server: its form, which Save writes, and for a saved one where its
/// connection stands and what it offers.
class McpServerPage extends ConsumerStatefulWidget {
  const McpServerPage({super.key, required this.at, this.server});

  final ScopeAddress at;

  /// Null for a server being added.
  final McpServerConfig? server;

  @override
  ConsumerState<McpServerPage> createState() => _McpServerPageState();
}

class _McpServerPageState extends ConsumerState<McpServerPage> {
  late final _lists = ref.read(mcpServerListsProvider);
  late final McpServerDraft _draft = switch (widget.server) {
    null => McpServerDraft.fresh(),
    RemoteMcpServer server => McpServerDraft.of(
      server,
      secretOf: (name) => _lists.secretOf(server, name),
      clientSecret: _lists.clientSecretOf(server),
    ),
    final server => McpServerDraft.of(
      server,
      secretOf: (name) => _lists.secretOf(server, name),
    ),
  };
  bool _edited = false;

  /// Whether the form has been saved once, so a problem shows only after a
  /// try rather than while the user is still typing.
  bool _tried = false;

  void _change(void Function() edit) => setState(() {
    edit();
    _edited = true;
  });

  McpDraftProblem? get _problem =>
      _draft.problem((name) => _lists.nameFree(widget.at, name, id: _draft.id));

  Future<void> _save() async {
    setState(() => _tried = true);
    if (_problem != null) return;
    await _lists.save(
      widget.at,
      _draft.config,
      secrets: _draft.secrets,
      clientSecret: _draft.clientSecret.isEmpty ? null : _draft.clientSecret,
    );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete(McpServerConfig server) async {
    final tr = context.tr;
    final sure = await confirm(
      context,
      title: tr.mcp.deleteServer,
      message: tr.mcp.deleteQuestion(name: server.name),
      confirmLabel: tr.common.delete,
      destructive: true,
    );
    if (!sure || !mounted) return;
    await _lists.remove(widget.at, server);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final server = widget.server;
    return DiscardGuard(
      edited: () => _edited,
      child: Scaffold(
        appBar: PageBar(
          title: server?.name ?? tr.mcp.newServer,
          leading: PageLeading.close,
          actions: [
            if (server != null)
              PageAction.icon(
                icon: Icons.delete_outline,
                label: tr.mcp.deleteServer,
                onPressed: () => guarded(context, () => _delete(server)),
              ),
            PageAction.text(
              label: tr.common.save,
              prominent: true,
              onPressed: _edited || server == null
                  ? () => guarded(context, _save)
                  : null,
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              _McpServerForm(
                draft: _draft,
                problem: _tried ? _problem : null,
                runsLocal: _lists.runsLocal,
                onChange: _change,
              ),
              // What it offers is the saved server's, not the draft's.
              if (server != null && server.enabled && !_edited)
                _McpServerConnection(server),
            ],
          ),
        ),
      ),
    );
  }
}

/// The server's settings, written into [draft].
class _McpServerForm extends StatelessWidget {
  const _McpServerForm({
    required this.draft,
    required this.problem,
    required this.runsLocal,
    required this.onChange,
  });

  final McpServerDraft draft;
  final McpDraftProblem? problem;
  final bool runsLocal;
  final void Function(void Function() edit) onChange;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    String? errorFor(McpDraftProblem shown) => problem != shown
        ? null
        : switch (shown) {
            McpDraftProblem.nameInvalid => tr.mcp.nameInvalid,
            McpDraftProblem.nameTaken => tr.mcp.nameTaken,
            McpDraftProblem.urlInvalid => tr.mcp.urlInvalid,
            McpDraftProblem.commandMissing => tr.mcp.commandMissing,
          };
    Widget field({
      required String label,
      required String value,
      required void Function(String) set,
      String? hint,
      String? error,
      bool secret = false,
      int? lines = 1,
    }) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextFormField(
        initialValue: value,
        obscureText: secret,
        minLines: lines == null ? 2 : null,
        maxLines: lines,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: label,
          helperText: hint,
          helperMaxLines: 3,
          errorText: error,
        ),
        onChanged: (text) => onChange(() => set(text)),
      ),
    );
    final remote = draft.kind == McpServerKindChoice.remote;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field(
          label: tr.mcp.name,
          value: draft.name,
          hint: tr.mcp.nameHint,
          error:
              errorFor(McpDraftProblem.nameInvalid) ??
              errorFor(McpDraftProblem.nameTaken),
          set: (text) => draft.name = text.trim(),
        ),
        field(
          label: tr.mcp.note,
          value: draft.note,
          hint: tr.mcp.noteHint,
          lines: null,
          set: (text) => draft.note = text,
        ),
        if (runsLocal)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: SegmentedButton<McpServerKindChoice>(
              segments: [
                ButtonSegment(
                  value: McpServerKindChoice.remote,
                  label: Text(tr.mcp.remote),
                  icon: const Icon(Icons.cloud_outlined),
                ),
                ButtonSegment(
                  value: McpServerKindChoice.local,
                  label: Text(tr.mcp.local),
                  icon: const Icon(Icons.terminal),
                ),
              ],
              selected: {draft.kind},
              onSelectionChanged: (picked) =>
                  onChange(() => draft.kind = picked.single),
            ),
          ),
        if (remote) ...[
          field(
            label: tr.mcp.url,
            value: draft.url,
            error: errorFor(McpDraftProblem.urlInvalid),
            set: (text) => draft.url = text,
          ),
          SectionHeader(tr.mcp.headers, description: tr.mcp.headersHint),
        ] else ...[
          field(
            label: tr.mcp.command,
            value: draft.command,
            hint: isPhone ? tr.mcp.localOnPhone : null,
            error: errorFor(McpDraftProblem.commandMissing),
            set: (text) => draft.command = text,
          ),
          field(
            label: tr.mcp.arguments,
            value: draft.arguments,
            hint: tr.mcp.argumentsHint,
            lines: null,
            set: (text) => draft.arguments = text,
          ),
          SectionHeader(tr.mcp.variables, description: tr.mcp.variablesHint),
        ],
        EnvironmentRows(
          env: draft.secrets,
          addLabel: remote ? tr.mcp.addHeader : null,
          onSaved: (pairs) async => onChange(() => draft.secrets = pairs),
        ),
        if (remote) ...[
          field(
            label: tr.mcp.clientId,
            value: draft.clientId,
            hint: tr.mcp.clientIdHint,
            set: (text) => draft.clientId = text,
          ),
          if (draft.clientId.trim().isNotEmpty)
            field(
              label: tr.mcp.clientSecret,
              value: draft.clientSecret,
              secret: true,
              set: (text) => draft.clientSecret = text,
            ),
        ],
        _ProtocolVersionField(
          version: draft.protocolVersion,
          onChanged: (version) =>
              onChange(() => draft.protocolVersion = version),
        ),
      ],
    );
  }
}

/// Which protocol version the server is spoken to in: found out, unless the
/// user names one.
class _ProtocolVersionField extends StatelessWidget {
  const _ProtocolVersionField({required this.version, required this.onChanged});

  final String? version;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final versions = [for (final protocol in mcpProtocols) protocol.version];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: DropdownButtonFormField<String?>(
        // One of a newer build's is found out here, as connecting does.
        initialValue: versions.contains(version) ? version : null,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: tr.mcp.protocolVersion,
          helperText: tr.mcp.protocolVersionHint,
          helperMaxLines: 3,
        ),
        items: [
          DropdownMenuItem(value: null, child: Text(tr.mcp.detectVersion)),
          for (final version in versions)
            DropdownMenuItem(value: version, child: Text(version)),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

/// A saved server's connection: where it stands, the sign-in a remote one
/// may want, and what it offers.
class _McpServerConnection extends ConsumerWidget {
  const _McpServerConnection(this.server);

  final McpServerConfig server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final accounts = ref.read(mcpAccountsProvider);
    final status = ref.watch(mcpStatusProvider(server)).value;
    final offers = ref.watch(mcpOfferingsProvider(server));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        SectionHeader(tr.mcp.server),
        ListTile(
          leading: Icon(switch (status) {
            McpConnected() => Icons.check_circle_outline,
            McpNeedsSignIn() => Icons.lock_outline,
            McpFailed() => Icons.error_outline,
            _ => Icons.sync,
          }),
          title: Text(mcpStatusWords(tr, status ?? const McpIdle())),
          trailing: status is McpFailed
              ? TextButton(
                  onPressed: () => ref.invalidate(mcpOfferingsProvider(server)),
                  child: Text(tr.mcp.connect),
                )
              : null,
        ),
        if (server case final RemoteMcpServer server)
          if (accounts.signedIn(server))
            ListTile(
              title: Text(tr.mcp.signedIn),
              trailing: TextButton(
                onPressed: () => guarded(context, () async {
                  await accounts.signOut(server);
                  ref.invalidate(mcpOfferingsProvider(server));
                }),
                child: Text(tr.mcp.signOut),
              ),
            )
          else if (status is McpNeedsSignIn)
            ListTile(
              trailing: FilledButton(
                onPressed: () => guarded(context, () async {
                  await accounts.signIn(server);
                  ref.invalidate(mcpOfferingsProvider(server));
                }),
                child: Text(tr.mcp.signIn),
              ),
            ),
        if (offers.value case final offers?) ...[
          _Offered(
            title: tr.mcp.tools,
            items: [
              for (final tool in offers.tools)
                (
                  name: tool.shownName,
                  about: [
                    if (tool.hints.readOnly) tr.mcp.readsOnly,
                    ?tool.description,
                  ].join(" · "),
                ),
            ],
          ),
          _Offered(
            title: tr.mcp.prompts,
            items: [
              for (final prompt in offers.prompts)
                (
                  name: mcpPromptCommand(server.name, prompt.name),
                  about: prompt.description ?? prompt.title ?? "",
                ),
            ],
          ),
          _Offered(
            title: tr.mcp.resources,
            items: [
              for (final resource in offers.resources)
                (
                  name: resource.title ?? resource.name,
                  about: resource.description ?? resource.uri,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// One list of what a server offers, read-only: what each is called and
/// what it says of itself.
class _Offered extends StatelessWidget {
  const _Offered({required this.title, required this.items});

  final String title;
  final List<({String name, String about})> items;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(title),
      if (items.isEmpty)
        ListTile(dense: true, title: Text(context.tr.mcp.nothing)),
      for (final item in items)
        ListTile(
          dense: true,
          title: Text(item.name),
          subtitle: item.about.isEmpty
              ? null
              : Text(item.about, maxLines: 3, overflow: TextOverflow.ellipsis),
        ),
    ],
  );
}

/// [status] in a few words, for a server's row and its page.
String mcpStatusWords(Translations tr, McpStatus status) => switch (status) {
  McpIdle() => tr.mcp.notConnected,
  McpConnecting() => tr.mcp.connecting,
  McpConnected(:final discovery) => switch (discovery.server?.title ??
      discovery.server?.name) {
    final String name when name.isNotEmpty => tr.mcp.connectedTo(server: name),
    _ => tr.mcp.connected,
  },
  McpNeedsSignIn() => tr.mcp.needsSignIn,
  McpFailed(:final message) => tr.mcp.failed(reason: message),
};
