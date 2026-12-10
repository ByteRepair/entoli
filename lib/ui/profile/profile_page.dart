import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/tone.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/discard_guard.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/widgets/text_file_page.dart";

import "../../app/profile_draft.dart";
import "../../core/platform/form_factor.dart";
import "../../providers.dart";
import "../settings/category_host.dart";
import "../widgets/prompt_field.dart";
import "../widgets/resettable_field.dart";
import "../widgets/section_header.dart";
import "linked_instructions.dart";

/// Open [project]'s instructions. The app's profile is a Settings category.
Future<void> openProfile(BuildContext context, {required String project}) =>
    openDrawer(context, (_) => ProfilePage(project: project));

/// Edits a [ProfileDraft]: what a turn knows about the user, or with a
/// [project] that project's instructions. Saved whole, by Save.
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key, required String this.project});

  /// The app's profile, as Settings' Profile category: no bar of its own.
  const ProfilePage.inSettings({super.key}) : project = null;

  final String? project;

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  ProfileDraft? _draft;
  Object? _failed;
  final _busy = ValueNotifier(false);
  final _name = TextEditingController();
  final _dob = TextEditingController();
  final _religion = TextEditingController();
  final _profession = TextEditingController();

  SettingsCategoryHost? _settings;
  ({bool loaded, bool edited})? _barState;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.project == null && _settings == null) {
      _settings = SettingsCategoryHost.of(context)?..track(_edited);
    }
  }

  bool _edited() => _draft?.edited ?? false;

  @override
  void dispose() {
    _settings?.track(null);
    _busy.dispose();
    _name.dispose();
    _dob.dispose();
    _religion.dispose();
    _profession.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final ProfileDraft draft;
    try {
      draft = await ref
          .read(profileEditorProvider)
          .load(project: widget.project);
    } catch (e) {
      logFailure("profile", "could not read the profile", e);
      if (mounted) setState(() => _failed = e);
      return;
    }
    if (!mounted) return;
    _name.text = draft.name;
    _dob.text = draft.dob;
    _religion.text = draft.religion;
    _profession.text = draft.profession;
    setState(() => _draft = draft);
  }

  void _edit(void Function(ProfileDraft draft) change) =>
      setState(() => change(_draft!));

  Future<void> _save() => whileBusy(context, _busy, () async {
    final written = _draft!.checkpoint();
    final refusal = await ref
        .read(profileEditorProvider)
        .save(_draft!, context.tr);
    if (!mounted) return;
    if (refusal != null) return say(context, refusal);
    if (_settings == null) return Navigator.of(context).pop();
    setState(() => _draft!.saved(written));
    notify(context, context.tr("Profile saved."));
  });

  Future<void> _clear() async {
    if (!await confirm(
          context,
          title: context.tr("Reset the profile?"),
          message: context.tr(
            "Every field is emptied. Nothing is written until Save.",
          ),
          confirmLabel: context.tr("Reset"),
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    _name.clear();
    _dob.clear();
    _religion.clear();
    _profession.clear();
    _edit((d) => d.clear());
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final first = DateTime(1900);
    // A date typed by hand can be outside what the picker offers, which it
    // asserts against.
    final typed = DateTime.tryParse(_dob.text.trim());
    final initial = typed == null || typed.isBefore(first) || typed.isAfter(now)
        ? DateTime(now.year - 30)
        : typed;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    String two(int n) => n.toString().padLeft(2, "0");
    _dob.text = "${picked.year}-${two(picked.month)}-${two(picked.day)}";
    _edit((d) => d.dob = _dob.text);
  }

  Future<void> _link() => whileBusy(context, _busy, () async {
    final picked = await ref
        .read(filePickerProvider)
        .files(confirmLabel: context.tr("Add"));
    if (mounted) _edit((d) => d.link([for (final file in picked) file.path]));
  });

  void _open(String path) =>
      openTextFile(context, path, _draft!.nameOf(context.tr, path));

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    final global = widget.project == null;
    final body = Column(
      children: [
        BusyBar(_busy),
        Expanded(
          child: draft == null
              ? Center(
                  child: _failed == null
                      ? const CircularProgressIndicator()
                      : Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                context.tr(
                                  "Could not read the profile: {error}",
                                  {"error": _failed},
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextButton(
                                onPressed: () {
                                  setState(() => _failed = null);
                                  _load();
                                },
                                child: Text(context.tr("Try again")),
                              ),
                            ],
                          ),
                        ),
                )
              : ListView(
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    if (global) ..._about(draft),
                    ..._style(draft),
                    ..._instructions(draft),
                    if (isDesktop) ..._files(draft),
                  ],
                ),
        ),
      ],
    );
    // Serialises the whole draft, so once a build.
    final edited = _edited();
    final actions = [
      PageAction.icon(
        icon: Icons.restart_alt,
        label: context.tr("Reset"),
        onPressed: draft == null ? null : _clear,
      ),
      // Off until there is something to save, so an edit shows it is unsaved.
      PageAction.text(
        label: context.tr("Save"),
        prominent: true,
        onPressed: edited ? _save : null,
      ),
    ];
    // In Settings the bar is Settings', and so is asking before leaving.
    if (_settings case final host?) {
      // Pushed when they change, not every build.
      final state = (loaded: draft != null, edited: edited);
      if (_barState != state) {
        _barState = state;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) host.actions.value = actions;
        });
      }
      return Material(child: body);
    }
    return DiscardGuard(
      edited: _edited,
      child: Scaffold(
        appBar: PageBar(
          title: context.tr(global ? "Profile" : "Project instructions"),
          actions: actions,
        ),
        body: body,
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller,
    void Function(String) set, {
    String? hint,
    Widget? suffix,
  }) => LabelledField(
    label: context.tr(label),
    child: TextField(
      controller: controller,
      decoration: InputDecoration(
        hintText: context.tr(hint ?? "Not set"),
        suffixIcon: suffix,
      ),
      onChanged: (text) => _edit((_) => set(text)),
    ),
  );

  List<Widget> _about(ProfileDraft draft) => [
    SectionHeader(
      context.tr("About you"),
      description: context.tr("In every turn, in every project."),
    ),
    _field("Name", _name, (v) => draft.name = v),
    _field(
      "Date of birth",
      _dob,
      (v) => draft.dob = v,
      hint: "YYYY-MM-DD",
      suffix: IconButton(
        icon: const Icon(Icons.calendar_today),
        tooltip: context.tr("Pick date"),
        onPressed: _pickDate,
      ),
    ),
    _field("Religion", _religion, (v) => draft.religion = v),
    _field("Profession", _profession, (v) => draft.profession = v),
  ];

  List<Widget> _style(ProfileDraft draft) {
    final references = context.tr("Numbered references");
    final referencesDetail = context.tr(
      "Number the web pages a reply used and list them at the end",
    );
    // The app's level stores none as nothing.
    final tone = draft.tone ?? Tone.none;
    return [
      SectionHeader(
        context.tr("How replies are worded"),
        description: context.tr(
          draft.global
              ? "In every turn. A project can give its own answers."
              : "In place of the app's answer, in this project's chats.",
        ),
      ),
      if (draft.global) ...[
        ResettableDropdown<Tone>(
          label: context.tr("Tone"),
          value: tone,
          offersUnset: false,
          standard: Tone.none,
          options: {
            for (final tone in Tone.values) tone: context.tr(tone.label),
          },
          onChanged: (tone) => _edit((d) => d.tone = tone),
          reset: tone == Tone.none
              ? null
              : _reset(
                  context.tr("Tone"),
                  TheDefault(context.tr(Tone.none.label)),
                  held: draft.tone,
                  back: Tone.none,
                  write: (d, tone) => d.tone = tone,
                ),
        ),
        ResettableSwitch(
          title: references,
          subtitle: referencesDetail,
          value: draft.citations == true,
          onChanged: (on) => _edit((d) => d.citations = on),
          reset: draft.citations == true
              ? _reset(
                  references,
                  TheDefault(context.tr("off")),
                  held: true,
                  back: false,
                  write: (d, on) => d.citations = on,
                )
              : null,
        ),
      ] else ...[
        ResettableDropdown<Tone>(
          label: context.tr("Tone"),
          value: draft.tone,
          inherited: context.tr(draft.appTone.label),
          options: {
            for (final tone in Tone.values.skip(1))
              tone: context.tr(tone.label),
          },
          onChanged: (tone) => _edit((d) => d.tone = tone),
          reset: draft.tone == null
              ? null
              : _reset(
                  context.tr("Tone"),
                  TheLevelAbove(Owner.app, context.tr(draft.appTone.label)),
                  held: draft.tone,
                  back: null,
                  write: (d, tone) => d.tone = tone,
                ),
        ),
        ResettableSwitch(
          title: references,
          subtitle: referencesDetail,
          value: draft.citations ?? draft.appCitations,
          onChanged: (on) => _edit((d) => d.citations = on),
          reset: draft.citations == null
              ? null
              : _reset(
                  references,
                  TheLevelAbove(
                    Owner.app,
                    context.tr(draft.appCitations ? "on" : "off"),
                  ),
                  held: draft.citations,
                  back: null,
                  write: (d, on) => d.citations = on,
                ),
        ),
      ],
    ];
  }

  /// A reset of one field of the draft, from [held] to [back]; like every
  /// edit here, written by Save.
  Reset _reset<T>(
    String title,
    ResetTarget to, {
    required T held,
    required T back,
    required void Function(ProfileDraft draft, T value) write,
  }) => Reset(
    title: title,
    to: to,
    restore: () => _edit((d) => write(d, back)),
    undo: () => _edit((d) => write(d, held)),
  );

  List<Widget> _instructions(ProfileDraft draft) => [
    SectionHeader(
      context.tr("Instructions"),
      description: context.tr(
        draft.global
            ? "Read by every user project's turns; the built-in projects run "
                  "on the app's own note. Stored at the root of your data "
                  "directory, where a conversation's commands cannot reach them."
            : "The AGENTS.md at this project's workspace root, read by every "
                  "chat's turn in it.",
      ),
    ),
    // No completions: an `@` here is a file to pull in, not an agent.
    PromptField(
      label: context.tr("General instructions"),
      value: draft.instructions,
      completions: false,
      // Only the project's file follows `@path`, so no example on the app's.
      hint: context.tr(
        draft.global
            ? "Standing rules for the agent, applied to every turn"
            : "Standing rules for this project's chats\n\n"
                  "Pull in a file from the project workspace with a line "
                  "like:\n@docs/style.md",
      ),
      onChanged: (text) => _edit((d) => d.instructions = text),
    ),
  ];

  List<Widget> _files(ProfileDraft draft) {
    if (draft.global) {
      return [
        SectionHeader(
          context.tr("Linked files"),
          description: context.tr(
            "Instruction files elsewhere on this computer, such as a "
            "CLAUDE.md, read after your general instructions in this order. "
            "Hold a row to move it.",
          ),
        ),
        LinkedFileList(
          files: draft.linked,
          missing: draft.missing,
          nameOf: (path) => draft.nameOf(context.tr, path),
          onOpen: _open,
          onRemove: (path) => _edit((d) => d.unlink(path)),
          onReorder: (from, to) => _edit((d) => d.move(from, to)),
          onAdd: _link,
        ),
      ];
    }
    final rows = draft.instructionFiles;
    if (rows.isEmpty) return const [];
    return [
      SectionHeader(
        context.tr("Instruction files"),
        description: context.tr(
          "Your instructions, as this project's chats read them.",
        ),
      ),
      for (final path in rows)
        InstructionFileTile(
          path: path,
          name: draft.nameOf(context.tr, path),
          missing: draft.missing.contains(path),
          onTap: () => _open(path),
          trailing: Switch(
            value: !draft.off.contains(path),
            onChanged: (on) => _edit((d) => d.switchFile(path, on)),
          ),
        ),
    ];
  }
}
