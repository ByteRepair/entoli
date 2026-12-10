import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/project.dart" show projectName;
import "package:entoli_core/store/prompts/skill_validate.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/discard_guard.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/prompts/own_prompts.dart";
import "../../app/prompts/skill_files.dart";
import "../../providers.dart";
import "../widgets/resettable_field.dart" show LabelledField;
import "../widgets/section_header.dart";
import "skill_editor.dart";

/// Open the page that makes a skill in [project], the default project's
/// where it is null.
Future<void> openNewSkill(BuildContext context, {String? project}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => NewSkillPage(project: project)),
    );

/// A new skill's name and description, then Edit skill: the skill is
/// written, and this page gives way to the workspace explorer over the
/// skill's own folder, where its SKILL.md and anything beside it are
/// written. The skills directory is read-only between the app's writes, so
/// each of the explorer's writes unlocks it for that write alone.
class NewSkillPage extends ConsumerStatefulWidget {
  const NewSkillPage({super.key, this.project});

  final String? project;

  @override
  ConsumerState<NewSkillPage> createState() => _NewSkillPageState();
}

class _NewSkillPageState extends ConsumerState<NewSkillPage> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _busy = ValueNotifier(false);

  SkillFiles get _files => SkillFiles(ref.read(appConfigProvider));

  @override
  void initState() {
    super.initState();
    _name.addListener(_redraw);
    _description.addListener(_redraw);
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _busy.dispose();
    super.dispose();
  }

  void _redraw() => setState(() {});

  String get _typedName => _name.text.trim();
  String get _typedDescription => _description.text.trim();

  /// Why the name will not do, or null. Nothing is said before anything is
  /// typed.
  String? get _nameProblem {
    final name = _typedName;
    if (name.isEmpty) return null;
    if (!skillNameOk(name)) {
      return context.tr(
        "Lowercase letters, digits and single hyphens, up to {n} characters.",
        {"n": skillNameMax},
      );
    }
    if (_files.has(name, target: widget.project)) {
      return context.tr("This project already has a skill called {name}.", {
        "name": name,
      });
    }
    return null;
  }

  String? get _descriptionProblem =>
      _typedDescription.length > skillDescriptionMax
      ? context.tr("Up to {n} characters.", {"n": skillDescriptionMax})
      : null;

  bool get _ready =>
      _typedName.isNotEmpty &&
      _typedDescription.isNotEmpty &&
      _nameProblem == null &&
      _descriptionProblem == null;

  /// Written, then replaced by the explorer over it. The library is read
  /// again on both sides, so the skill is offered as soon as it exists and
  /// as it reads once the explorer is left.
  Future<void> _edit() async {
    final name = _typedName;
    final project = widget.project;
    final files = _files;
    final changes = ref.read(promptChangesProvider);
    final navigator = Navigator.of(context);
    var created = false;
    await whileBusy(context, _busy, () async {
      await files.create(name, _typedDescription, target: project);
      await changes.reload(project);
      created = true;
    });
    if (!created || !mounted) return;
    await navigator.pushReplacement(
      skillEditorRoute(ref, name, project: project),
    );
    await changes.reload(project);
  }

  @override
  Widget build(BuildContext context) {
    return DiscardGuard(
      edited: () => _name.text.isNotEmpty || _description.text.isNotEmpty,
      child: Scaffold(
        appBar: PageBar(
          title: context.tr("New skill"),
          subtitle: projectName(context.tr, widget.project),
        ),
        body: Column(
          children: [
            BusyBar(_busy),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  SectionHeader(
                    context.tr("About it"),
                    description: context.tr(
                      "Offered as /name in the composer. The description "
                      "is what the agent reads to decide when to load it.",
                    ),
                  ),
                  LabelledField(
                    label: context.tr("Name"),
                    child: TextField(
                      controller: _name,
                      autofocus: true,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        hintText: "review-pull-request",
                        errorText: _nameProblem,
                      ),
                    ),
                  ),
                  LabelledField(
                    label: context.tr("Description"),
                    child: TextField(
                      controller: _description,
                      minLines: 2,
                      maxLines: null,
                      decoration: InputDecoration(
                        hintText: context.tr(
                          "What it does, and when the agent should use it",
                        ),
                        errorText: _descriptionProblem,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ValueListenableBuilder(
                        valueListenable: _busy,
                        builder: (context, busy, _) => FilledButton.icon(
                          icon: const Icon(Icons.edit_outlined),
                          label: Text(context.tr("Edit skill")),
                          onPressed: _ready && !busy ? _edit : null,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
