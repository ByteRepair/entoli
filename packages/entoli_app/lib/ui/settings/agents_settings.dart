import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/model/agent_face.dart";
import "package:entoli_core/model/bot_avatar/spec.dart";
import "package:entoli_core/model/file_picker.dart";
import "package:entoli_core/model/attachment_picker.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart" show promptsDirUserWritable;
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/agent/integrations/catalog.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/store/prompts/skill_import.dart" show isFolderName;
import "package:entoli_core/view/translation.dart";

import "../../app/marketplace/install.dart" show PromptInstall;
import "../../app/prompts/agent_files.dart";
import "../../app/prompts/agent_tools.dart";
import "../../app/prompts/own_prompts.dart";
import "../../app/settings/integrations.dart";
import "../../app/settings/model_roles.dart" show defaultRole;
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../data/prompts/agent_pictures.dart" show readOwnAgentFace;
import "../../app/devices/project.dart";
import "package:entoli_core/agent/mcp/mcp_server.dart" show McpServerKind;
import "../../providers.dart";
import "../bot_avatar/bot_avatar_editor.dart";
import "../widgets/add_button_row.dart";
import "package:entoli_core/view/widgets/agent_picture.dart";
import "package:entoli_core/view/widgets/anchored_menu.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/discard_guard.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "../widgets/prompt_field.dart";
import "../widgets/model_picker.dart";
import "../widgets/resettable_field.dart" show LabelledField;
import "../widgets/section_header.dart";
import "../widgets/unfolding_switch_tile.dart";
import "copy_install_link.dart";
import "settings_category.dart";
import "settings_part_page.dart";

const _agentFiles = FileTypes(
  label: "Agent",
  extensions: ["md"],
  mimeTypes: ["text/markdown"],
  uniformTypeIdentifiers: ["net.daringfireball.markdown"],
);

class AgentsSettingsPage extends SettingsCategoryPage {
  const AgentsSettingsPage({super.key});

  @override
  SettingsCategory get category => SettingsCategory.agents;

  @override
  bool get scrolls => false;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("agents.list", AgentsSettings()),
  ];
}

/// The agents a message can address by name, at [at]: the default project's
/// on the app's page, a project's on its own.
class AgentsSettings extends ConsumerStatefulWidget {
  const AgentsSettings({super.key, this.at});

  /// Null is the app's page, the default project's.
  final ProjectAddress? at;

  @override
  ConsumerState<AgentsSettings> createState() => _AgentsSettingsState();
}

class _AgentsSettingsState extends ConsumerState<AgentsSettings> {
  final _busy = ValueNotifier(false);

  ProjectAddress get _address => widget.at ?? const ProjectAddress(null);

  String? get _project => _address.project;

  bool get _local => ref.read(projectProvider(_address.ref)).filesHere;

  bool get _writable => _local && promptsDirUserWritable(_project);

  AgentFiles get _files =>
      AgentFiles(ref.read(appConfigProvider), project: _project);

  @override
  void dispose() {
    _busy.dispose();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() work) =>
      whileBusy(context, _busy, work);

  Future<void> _add() async {
    final edit = await Navigator.of(context).push<AgentEdit>(
      MaterialPageRoute(
        builder: (_) => AgentEditorPage(
          initial: AgentDefinition.blank,
          isNew: true,
          project: _project,
        ),
      ),
    );
    if (edit == null || !mounted) return;
    final said = context.tr.settings.savedName(name: edit.agent.name);
    if (!await _mayReplace(edit.agent.name)) return;
    await _write(
      edit.agent.name,
      edit.agent.toSource(),
      face: edit.face,
      said: said,
    );
  }

  Future<void> _edit(PromptDocument agent) async {
    // This project's own face, not the tiers' answer: the editor edits the
    // level it writes, so an inherited face shows on the rows but not here.
    AgentFace? face;
    await _guard(() async {
      face = await readOwnAgentFace(
        ref.read(appConfigProvider),
        agent.name,
        project: _project,
      );
    });
    if (!mounted) return;
    final edit = await Navigator.of(context).push<AgentEdit>(
      MaterialPageRoute(
        builder: (_) => AgentEditorPage(
          initial: AgentDefinition.of(agent),
          isNew: false,
          project: _project,
          initialFace: face,
        ),
      ),
    );
    if (edit == null || !mounted) return;
    await _write(
      edit.agent.name,
      edit.agent.toSource(),
      removes: agent.name,
      face: edit.face,
      said: context.tr.settings.savedName(name: edit.agent.name),
    );
  }

  /// An agent written over another does not keep the face of the one it
  /// replaced.
  Future<void> _write(
    String name,
    String source, {
    String? removes,
    AgentFace? face,
    required String said,
  }) => _guard(() async {
    await _files.write(name, source, removes: removes, face: face);
    await ref.read(promptChangesProvider).reload(_project);
    if (mounted) notify(context, said);
  });

  Future<void> _delete(PromptDocument agent) async {
    final confirmed = await confirm(
      context,
      title: context.tr.settings.removeNameQuestion(name: agent.name),
      message: context.tr.settings.theAgentIsDeletedA,
      confirmLabel: context.tr.common.remove,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _guard(() async {
      await _files.delete(agent.name);
      await ref.read(promptChangesProvider).reload(_project);
      if (mounted) {
        notify(context, context.tr.settings.removedName(name: agent.name));
      }
    });
  }

  /// An imported `.md` lands under its file's own name.
  Future<void> _import() async {
    ({String name, String source})? read;
    await _guard(() async {
      final file = await ref
          .read(filePickerProvider)
          .file(types: _agentFiles.named(context.tr.chat.agent));
      if (file == null) return;
      read = AgentFiles.import(
        file.name,
        await file.readAsBytes(),
        refuse: (why) {
          if (mounted) say(context, why.said(context.tr));
        },
      );
    });
    final agent = read;
    if (agent == null || !mounted) return;
    final said = context.tr.settings.importedName(name: agent.name);
    if (!await _mayReplace(agent.name)) return;
    await _write(agent.name, agent.source, said: said);
  }

  /// False where [name] is already in this project's directory and the user
  /// would rather keep it.
  Future<bool> _mayReplace(String name) async {
    final replacing = PromptInstall(
      ref.read,
      target: _project,
    ).replacingAgent(name);
    return replacing == null ||
        await confirm(
          context,
          title: replacing.title,
          message: replacing.message,
          confirmLabel: context.tr.settings.replace,
        );
  }

  @override
  Widget build(BuildContext context) {
    final agents = ref
        .watch(ref.watch(projectProvider(_address.ref)).library)
        .entries(CompletionKind.agent);
    // Null while the scan is out: neither the actions nor the badge of an
    // entry is known until it lands.
    final own = _local ? ref.watch(ownAgentsProvider(_project)).value : null;
    final description = !_writable
        ? context.tr.settings.agentsOfProject
        : agents.isEmpty
        ? context.tr.settings.agentsNoneInstalled
        : context.tr.settings.agentsDescription;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              SectionHeader(context.tr.model.agents, description: description),
              for (final agent in agents) _row(agent, own),
              if (agents.isEmpty && own != null && own.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    context.tr.settings.somethingInTheAgentsDirectory,
                  ),
                ),
            ],
          ),
        ),
        // The avatar library is this device's, so a paired device's list
        // has no way to it.
        if (_local)
          AddButtonRow(
            child: ValueListenableBuilder(
              valueListenable: _busy,
              builder: (context, busy, _) => Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (_writable) ...[
                    OutlinedButton.icon(
                      icon: const Icon(Icons.add),
                      label: Text(context.tr.settings.addAgent),
                      onPressed: busy ? null : _add,
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.upload_file),
                      label: Text(context.tr.settings.importAgent),
                      onPressed: busy ? null : _import,
                    ),
                  ],
                  OutlinedButton.icon(
                    icon: const Icon(Icons.smart_toy_outlined),
                    label: Text(context.tr.settings.viewBotAvatars),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const BotAvatarEditorPage.browse(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        BusyBar(_busy),
      ],
    );
  }

  Widget _row(PromptDocument agent, Set<String>? own) {
    final inDir = own?.contains(agent.name);
    final owned = inDir == true && _writable;
    return PromptLibraryRow(
      kind: CompletionKind.agent,
      name: agent.name,
      project: _project,
      guard: _guard,
      // Live, and happy at a tap: a row scrolled out of view is not
      // painted, which stops its ticker until it is back.
      leading: _local
          ? AgentPicture(
              name: agent.name,
              project: _project,
              animate: true,
              reactToTap: true,
            )
          : null,
      subtitle: switch (agent.description) {
        final words? when words.isNotEmpty => words,
        _ => null,
      },
      onTap: owned ? () => _edit(agent) : null,
      onEdit: owned ? () => _edit(agent) : null,
      onRemove: owned ? () => _delete(agent) : null,
      origin: inDir == false
          ? promptOrigin(
              CompletionKind.agent,
              agent.name,
              _project,
            ).said(context.tr)
          : null,
      actions: _local,
    );
  }
}

/// What the editor hands back on save: the [agent] as edited and the [face]
/// it now has, null for none.
typedef AgentEdit = ({AgentDefinition agent, AgentFace? face});

/// A rename onto a name another agent holds is refused here; an add onto one
/// is the list's to confirm.
class AgentEditorPage extends ConsumerStatefulWidget {
  const AgentEditorPage({
    super.key,
    required this.initial,
    required this.isNew,
    this.project,
    this.initialFace,
  });

  /// Its keys the page does not edit are written back as they were.
  final AgentDefinition initial;

  final bool isNew;

  /// Whose directory a rename is checked against and whose library the
  /// system prompt completes from. Null is the default project.
  final String? project;

  final AgentFace? initialFace;

  @override
  ConsumerState<AgentEditorPage> createState() => _AgentEditorPageState();
}

class _AgentEditorPageState extends ConsumerState<AgentEditorPage> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final _description = TextEditingController(
    text: widget.initial.description,
  );
  late String _body = widget.initial.instructions;

  late final _servers = ref
      .read(mcpServersProvider)
      .configuredFor(widget.project);
  late final _tools = AgentToolPicks(
    widget.initial,
    connectors: [for (final server in _servers) McpServerKind(server)],
  );
  String? _nameError;

  late ModelChoice? _preferredLlm = widget.initial.preferredLlm;

  /// The app's own agents run on the chat's model, so only custom agents get
  /// a Preferred LLM field.
  bool get _mayPreferLlm => AgentDefinition.mayPreferLlm(_name.text.trim());

  /// Touched with [_face] null is "removed on save"; untouched is "leave it
  /// alone".
  late AgentFace? _face = widget.initialFace;
  bool _faceTouched = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  bool get _edited =>
      _name.text != widget.initial.name ||
      _description.text != widget.initial.description ||
      _body != widget.initial.instructions ||
      _tools.changed ||
      _preferredLlm != widget.initial.preferredLlm ||
      _faceTouched;

  void _pick(AgentFace? face) => setState(() {
    _face = face;
    _faceTouched = true;
  });

  Future<void> _chooseBot() async {
    final spec = await Navigator.of(context).push<BotAvatarSpec>(
      MaterialPageRoute(
        builder: (_) => BotAvatarEditorPage(
          initial: switch (_face) {
            AgentBot(:final spec) => spec,
            _ => null,
          },
        ),
      ),
    );
    if (spec != null && mounted) _pick(AgentBot(spec));
  }

  Future<void> _pickPicture() => guarded(context, () async {
    final picks = await pickAttachments(
      ref.read(filePickerProvider),
      AttachmentKind.image,
    );
    if (picks.isEmpty || !mounted) return;
    final attachment = picks.single;
    if (!attachment.filename.toLowerCase().endsWith(".png")) {
      say(context, context.tr.settings.thePictureIsSavedAs);
      return;
    }
    _pick(AgentPhoto(attachment.bytes));
  });

  String? _problem(String name) {
    if (name.isEmpty) return context.tr.settings.aNameIsRequired;
    if (!isFolderName(name)) {
      return context.tr.settings.thatNameCannotBeA;
    }
    final renaming = !widget.isNew && name != widget.initial.name;
    final files = AgentFiles(
      ref.read(appConfigProvider),
      project: widget.project,
    );
    if (renaming && files.has(name)) {
      return context.tr.settings.anAgentWithThatName;
    }
    return null;
  }

  void _save() {
    final name = _name.text.trim();
    final problem = _problem(name);
    if (problem != null) {
      setState(() => _nameError = problem);
      return;
    }
    // A .md with no body is not loadable.
    if (_body.trim().isEmpty) {
      say(context, context.tr.settings.writeTheSystemPromptFirst);
      return;
    }
    Navigator.of(context).pop((
      agent: widget.initial
          .edited(
            name: name,
            description: _description.text,
            instructions: _body,
            tools: _tools.written,
          )
          .withPreferredLlm(_preferredLlm),
      face: _face,
    ));
  }

  Widget? _group(ToolGroup group) {
    final tools = [
      for (final tool in grantableAgentTools)
        if (tool.group == group) tool,
    ];
    if (tools.isEmpty) return null;
    return UnfoldingSwitchTile(
      title: group.label.said(context.tr),
      value: _tools.groupOn(group),
      onChanged: (on) => setState(() => _tools.setGroup(group, on)),
      children: [
        for (final tool in tools)
          SwitchListTile(
            dense: true,
            contentPadding: const EdgeInsets.only(left: 16),
            title: Text(tool.id),
            subtitle: Text(
              tool.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            value: _tools.isOn(tool),
            onChanged: (on) => setState(() => _tools.set(tool, on)),
          ),
      ],
    );
  }

  /// One switch per integration this build knows, whichever this device
  /// runs: the agent's file reaches the user's other devices too.
  List<Widget> _integrations() {
    final here = {
      for (final state
          in ref.watch(integrationStatesProvider).value ?? const [])
        if (state.live) state.integration.kind.id,
    };
    return [
      for (final kind in integrationKinds)
        SwitchListTile(
          contentPadding: EdgeInsetsDirectional.only(
            start: 32.0 * (kind.lineage.length - 1),
          ),
          title: Text(kind.label.said(context.tr)),
          subtitle: Text(
            here.contains(kind.id)
                ? kind.description.said(context.tr)
                : context.tr.settings.descriptionNotSwitchedOnOn(
                    description: kind.description.said(context.tr),
                  ),
          ),
          value: _tools.grants(kind),
          onChanged: kind.parent == null || _tools.grants(kind.parent!)
              ? (on) => setState(() => _tools.grant(kind, on))
              : null,
        ),
    ];
  }

  Widget _faceRow() {
    final face = _face;
    return Row(
      children: [
        Builder(
          builder: (button) => Tooltip(
            message: context.tr.settings.changeTheProfilePicture,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () async {
                PopupMenuItem<VoidCallback> item(
                  IconData icon,
                  String label,
                  VoidCallback action,
                ) => PopupMenuItem(
                  value: action,
                  child: ListTile(leading: Icon(icon), title: Text(label)),
                );
                final action = await showAnchoredMenu(button, [
                  item(
                    Icons.upload_outlined,
                    context.tr.settings.uploadPhoto,
                    _pickPicture,
                  ),
                  item(
                    Icons.smart_toy_outlined,
                    face is AgentBot
                        ? context.tr.settings.editBotAvatar
                        : context.tr.settings.useBotAvatar,
                    _chooseBot,
                  ),
                  if (face != null)
                    item(
                      Icons.close,
                      context.tr.common.remove,
                      () => _pick(null),
                    ),
                ]);
                if (button.mounted) action?.call();
              },
              child: AgentPictureImage(face: face, size: 64, animate: true),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            !_faceTouched
                ? switch (face) {
                    null => context.tr.settings.noPictureTapTheCircle,
                    AgentPhoto() => context.tr.settings.theAgentsPicture,
                    AgentBot(:final spec) =>
                      context.tr.settings.theAgentsBotAvatarName(
                        name: spec.definition.name,
                      ),
                  }
                : switch (face) {
                    null => context.tr.settings.thePictureIsRemovedOn,
                    AgentPhoto() => context.tr.settings.aNewPictureIsSet,
                    AgentBot(:final spec) => context.tr.settings.nameIsSetAsThe(
                      name: spec.definition.name,
                    ),
                  },
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => DiscardGuard(
    edited: () => _edited,
    message: context.tr.settings.throwAwayTheEditsTo,
    child: Scaffold(
      appBar: PageBar(
        title: widget.isNew
            ? context.tr.settings.addAgent
            : context.tr.settings.editName(name: widget.initial.name),
        leading: PageLeading.close,
        actions: [
          PageAction.text(label: context.tr.common.save, onPressed: _save),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          children: [
            _faceRow(),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              autofocus: widget.isNew,
              decoration: InputDecoration(
                labelText: context.tr.common.nameLabel,
                hintText: context.tr.settings.whatNameWillAddressThis,
                errorText: _nameError,
              ),
              onChanged: (_) => setState(() => _nameError = null),
            ),
            const SizedBox(height: 12),
            // Wraps and grows down rather than scrolling sideways, so the
            // whole of it is read before it is saved; Enter is still done.
            TextField(
              controller: _description,
              minLines: 1,
              maxLines: null,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: context.tr.common.description,
                hintText: context.tr.settings.shownInTheAgentMenu,
              ),
            ),
            const SizedBox(height: 12),
            if (_mayPreferLlm) ...[
              LabelledField(
                label: context.tr.settings.preferredLlm,
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ModelPicker(
                      title: context.tr.settings.preferredLlm,
                      choice: _preferredLlm ?? noModel,
                      standsFor: noModel,
                      slot: modelRoles.slotOf(defaultRole),
                      unsetLabel: context.tr.settings.chatModel,
                      onChanged: (choice) => setState(
                        () => _preferredLlm = choice == noModel ? null : choice,
                      ),
                    ),
                    const SizedBox(height: 4),
                    mutedParagraph(
                      context,
                      context.tr.settings.preferredLlmDescription,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            PromptField(
              label: context.tr.chat.systemPrompt,
              value: _body,
              hint: context.tr.settings.theSystemPromptTheAgent,
              project: widget.project,
              padding: EdgeInsets.zero,
              onChanged: (body) => setState(() => _body = body),
            ),
            SectionHeader(
              context.tr.settings.tools,
              description: context.tr.settings.whatThisAgentCanUse,
              padding: const EdgeInsets.only(top: 16),
            ),
            for (final group in ToolGroup.values) ?_group(group),
            SectionHeader(
              context.tr.catalog.integrations,
              description: context.tr.settings.whatOfTheDeviceThis,
              padding: const EdgeInsets.only(top: 16),
            ),
            ..._integrations(),
            if (_servers.isNotEmpty) ...[
              SectionHeader(
                context.tr.catalog.mcpServers,
                description: context.tr.settings.whichMcpServersThisAgent,
                padding: const EdgeInsets.only(top: 16),
              ),
              for (final server in _servers)
                SwitchListTile(
                  title: Text(server.name),
                  subtitle: Text(
                    McpServerKind(server).description.said(context.tr),
                  ),
                  value: _tools.grants(McpServerKind(server)),
                  onChanged: (on) =>
                      setState(() => _tools.grant(McpServerKind(server), on)),
                ),
            ],
          ],
        ),
      ),
    ),
  );
}
