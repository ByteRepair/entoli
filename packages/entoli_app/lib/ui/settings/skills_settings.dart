import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/file_picker.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart" show promptsDirUserWritable;
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/store/prompts/skill_import.dart";
import "package:entoli_core/view/translation.dart";

import "../../app/prompts/own_prompts.dart";
import "../../app/prompts/skill_files.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../app/devices/project.dart";
import "../../providers.dart";
import "../skills/new_skill_page.dart";
import "../skills/skill_view.dart";
import "../mcp/mcp_prompts_section.dart";
import "../widgets/add_button_row.dart";
import "../widgets/install_destination.dart";
import "../widgets/section_header.dart";
import "copy_install_link.dart";
import "settings_category.dart";
import "settings_part_page.dart";

const _skillFiles = FileTypes(
  label: "Skill",
  extensions: ["skill", "zip"],
  mimeTypes: ["application/zip"],
  uniformTypeIdentifiers: ["public.zip-archive"],
);

/// The Skills category: the default project's skills.
class SkillsSettingsPage extends SettingsCategoryPage {
  const SkillsSettingsPage({super.key});

  @override
  SettingsCategory get category => SettingsCategory.skills;

  @override
  bool get scrolls => false;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("skills.list", SkillsSettings()),
  ];
}

/// What the agent can be told to do by name, at [at]: the default project's
/// on the app's page, a project's on its own. Every row opens the skill's
/// view page; a folder of the project's own that the loader skipped is a
/// row of its own, with a warning, rather than an absence.
///
/// The import flow, and on the app's page where it lands, is the footer,
/// fixed to the bottom of the page so it does not scroll with the list.
class SkillsSettings extends ConsumerStatefulWidget {
  const SkillsSettings({super.key, this.at});

  /// Null is the app's page, the default project's, which imports into any
  /// project; a project's imports into itself.
  final ProjectAddress? at;

  @override
  ConsumerState<SkillsSettings> createState() => _SkillsSettingsState();
}

class _SkillsSettingsState extends ConsumerState<SkillsSettings> {
  final _busy = ValueNotifier(false);

  ProjectAddress get _address => widget.at ?? const ProjectAddress(null);

  bool get _global => widget.at == null;

  String? get _project => _address.project;

  bool get _local => ref.read(projectProvider(_address.ref)).filesHere;

  bool get _writable => _local && promptsDirUserWritable(_project);

  SkillFiles get _files =>
      SkillFiles(ref.read(appConfigProvider), project: _project);

  @override
  void dispose() {
    _busy.dispose();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() work) =>
      whileBusy(context, _busy, work);

  Future<void> _import() async {
    final target = _global ? ref.read(skillDestinationProvider) : _project;
    SkillPackage? package;
    await _guard(() async {
      final file = await ref
          .read(filePickerProvider)
          .file(types: _skillFiles.named(context.tr.transcript.skill));
      if (file == null) return;
      final bytes = await file.readAsBytes();
      try {
        package = parseSkillPackage(bytes);
      } on SkillImportException catch (e) {
        if (mounted) {
          say(context, context.tr.settings.thatFileCannotBeImportedWhy(why: e));
        }
      }
    });
    final skill = package;
    if (skill == null || !mounted) return;
    // Seen before it is installed, on the page an installed one has.
    await openSkillPage(
      context,
      SkillViewPage.install(
        PickedSkill(skill),
        destination: target,
        choosable: _global,
        importing: true,
      ),
    );
  }

  Future<void> _delete(String name) async {
    final confirmed = await confirm(
      context,
      title: context.tr.settings.removeNameQuestion(name: name),
      message: context.tr.settings.theSkillAndItsFiles,
      confirmLabel: context.tr.common.remove,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _guard(() async {
      await _files.delete(name);
      await ref.read(promptChangesProvider).reload(_project);
      if (mounted) {
        notify(context, context.tr.settings.removedName(name: name));
      }
    });
  }

  /// Made where an import would land: the picked project on the app's page,
  /// this one on a project's.
  void _new() => openNewSkill(
    context,
    project: _global ? ref.read(skillDestinationProvider) : _project,
  );

  void _open(String name, Phrase? origin, {required bool own}) => openSkillPage(
    context,
    SkillViewPage.library(
      LibrarySkill(name, project: _project, origin: origin),
      editable: own && _writable,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final skills = ref
        .watch(ref.watch(projectProvider(_address.ref)).library)
        .entries(CompletionKind.skill);
    // Null while the scan is out.
    final own = _local ? ref.watch(ownSkillsProvider(_project)).value : null;
    final loaded = {for (final skill in skills) skill.name};
    final skipped = [
      for (final name in own?.keys ?? const <String>[])
        if (!loaded.contains(name)) name,
    ]..sort();
    final description = !_writable
        ? context.tr.settings.namedProceduresTheAgentCanLoadIn
        : skills.isEmpty
        ? context.tr.settings.skillsNoneInstalled
        : context.tr.settings.skillsDescription;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              SectionHeader(context.tr.model.skills, description: description),
              for (final skill in skills) _row(skill.name, own),
              for (final name in skipped) _row(name, own, loaded: false),
              // A server's prompts are this device's, like its servers.
              if (_local) McpPromptsSection(project: _project),
            ],
          ),
        ),
        if (_writable) ...[
          if (_global)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: InstallDestination(
                value: ref.watch(skillDestinationProvider),
                onChanged: ref.read(skillDestinationProvider.notifier).pick,
              ),
            ),
          AddButtonRow(
            child: ValueListenableBuilder(
              valueListenable: _busy,
              builder: (context, busy, _) => Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    icon: const Icon(Icons.add),
                    label: Text(context.tr.settings.newSkill),
                    onPressed: busy ? null : _new,
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.upload_file),
                    label: Text(context.tr.settings.importSkill),
                    onPressed: busy ? null : _import,
                  ),
                ],
              ),
            ),
          ),
        ],
        BusyBar(_busy),
      ],
    );
  }

  /// No subtitle: the description is the view page's, and the row the way
  /// in. A paired device's files are not here to open or export.
  Widget _row(
    String name,
    Map<String, List<String>>? own, {
    bool loaded = true,
  }) {
    final inDir = own?.containsKey(name);
    final problems = own?[name] ?? const [];
    final origin = !loaded
        ? Phrase((tr) => tr.settings.notLoaded)
        : inDir == true
        ? null
        : promptOrigin(CompletionKind.skill, name, _project);
    return PromptLibraryRow(
      kind: CompletionKind.skill,
      name: name,
      project: _project,
      guard: _guard,
      subtitle: loaded ? null : context.tr.settings.notLoaded,
      onTap: _local ? () => _open(name, origin, own: inDir == true) : null,
      onRemove: inDir == true && _writable ? () => _delete(name) : null,
      origin: inDir == false && origin != null ? origin.said(context.tr) : null,
      warning: problems.isNotEmpty || !loaded,
      actions: _local,
      linkable: loaded,
    );
  }
}
