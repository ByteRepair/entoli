import "dart:convert";

import "../../model/config.dart" show instructionBlockHeader;
import "../../model/l10n/phrases.dart";
import "../../model/l10n/translation.dart";
import "../../model/models.dart";
import "../../model/tool_arg.dart";
import "../reader.dart" show SettingReader;
import "../activity.dart";
import "../translation.dart";

/// How one tool's calls are shown: an [Activity] like any other in a reply,
/// plus what voice mode says of a call and what the approval banner asks.
/// One class per tool that shows anything of its own; every other tool gets
/// the defaults. A call is matched by the name the log recorded, so a
/// mirrored chat, or an old one, shows whatever this device offers.
abstract class ToolActivity extends Activity {
  const ToolActivity();

  /// The tool's name, as the log records it.
  String get tool;

  /// What voice mode says the call did, or null to say nothing.
  String? spoken(Translation tr) =>
      tr(TranscriptPhrase.usedTool, {"tool": tool});

  /// The approval banner's icon and question for a call of this tool.
  (TranscriptGlyph, String) approval(Translation tr) =>
      (TranscriptGlyph.shield, tr(TranscriptPhrase.allowTool, {"tool": tool}));

  /// The argument set apart as the command the call ran.
  String? get commandArg => null;

  /// The detail's title, where the tool's name is not it.
  String? title(Run run, Translation tr) => null;

  /// The line under the detail's title.
  DetailStatus? status(Run run, Translation tr) => null;

  /// The label in place of the tool's name, where the call said what it was
  /// doing.
  String? summary(Run run, Translation tr) => null;

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final tr = reader.tr;
    final name = run.call?.name;
    final result = run.result;
    final outcome = result?.permissionOutcome(tr);
    final said =
        summary(run, tr) ??
        switch ((name, result)) {
          (null, null) => tr(TranscriptPhrase.usingTool),
          (null, _) => tr(TranscriptPhrase.usedToolLabel),
          (_, null) => tr(TranscriptPhrase.usingToolName, {"name": name}),
          _ => tr(TranscriptPhrase.usedToolName, {"name": name}),
        };
    return LabelNode(
      this,
      run,
      glyph: TranscriptGlyph.terminal,
      text: name == null || outcome == null
          ? said
          : tr(TranscriptPhrase.saidOutcome, {
              "said": said,
              "outcome": outcome,
            }),
      isError: run.failed || (result?.violations.isNotEmpty ?? false),
      busy: run.going && result == null,
    );
  }

  @override
  ActivityDetail? detail(SettingReader reader, Run run) {
    final tr = reader.tr;
    final call = run.call;
    final result = run.result;
    final arg = commandArg;
    return ActivityDetail(
      title: title(run, tr) ?? call?.name ?? tr(TranscriptPhrase.tool),
      glyph: TranscriptGlyph.terminal,
      command: arg == null ? null : stringArg(call?.argumentsJson, arg),
      status: status(run, tr),
      mono: true,
      sections: [
        ...runSections(tr, call, result, printing: run.printing, besides: arg),
        if (result != null && result.violations.isNotEmpty)
          DetailSection(
            label: tr(TranscriptPhrase.sandbox),
            body: result.violations.join("\n"),
            isError: true,
          ),
      ],
    );
  }
}

/// A tool run no tool claims: a result whose call is gone, or a tool this
/// build has no class for.
final class GenericToolActivity extends ToolActivity {
  const GenericToolActivity(this.tool);

  @override
  final String tool;
}

/// The sections of a tool run's detail. The Output section is cut below the
/// rendered-instructions header where a nested read appended one to the
/// result: the detail says what the file held, and the instructions block —
/// the model's reading, not the file's — lives in its own record's detail.
/// Cut at the last occurrence, since the block is appended at the tail.
/// [printing] stands in for output not returned yet; the argument named
/// [besides] is drawn above as the command, and left out here.
List<DetailSection> runSections(
  Translation tr,
  ToolCall? call,
  ToolResult? result, {
  String? printing,
  String? besides,
}) {
  final output = result?.output;
  String? shown = output ?? printing;
  if (output != null) {
    final at = output.lastIndexOf(instructionBlockHeader);
    if (at >= 0) shown = output.substring(0, at).trimRight();
  }
  return [
    DetailSection(
      label: tr(TranscriptPhrase.arguments),
      body: _argsBesides(call, besides),
    ),
    DetailSection(label: tr(TranscriptPhrase.output), body: shown),
    DetailSection(
      label: tr(TranscriptPhrase.error),
      body: result?.exceptionInfo,
      isError: true,
    ),
    DetailSection(
      label: tr(TranscriptPhrase.outcome),
      body: result?.permissionOutcome(tr),
    ),
  ];
}

String? _argsBesides(ToolCall? call, String? key) {
  final args = key == null ? null : decodeArgs(call?.argumentsJson);
  if (args == null || !args.containsKey(key)) {
    return call?.argumentsText ?? call?.argumentsJson;
  }
  final rest = {...args}..remove(key);
  return rest.isEmpty ? null : jsonEncode(rest);
}

/// What a recorded decision reads as, on a label and in its detail's
/// Outcome section: one helper so they cannot disagree. Null where the
/// result carries none: a log from before the field existed, or a call
/// nothing stood in front of.
String? _outcomeText(
  Translation tr,
  PermissionSource? source,
  List<PermissionTier> tiers,
  PermissionDecision? decided,
) {
  final verdict = decided == PermissionDecision.deny
      ? tr(TranscriptPhrase.deniedLower)
      : tr(TranscriptPhrase.allowed);
  final by = {"verdict": verdict};
  String? where() => switch (tiers) {
    [] => null,
    [PermissionTier.once] => tr(TranscriptPhrase.verdictByYou, by),
    [PermissionTier.chat] => tr(TranscriptPhrase.verdictByThisChatsRules, by),
    [PermissionTier.project] => tr(
      TranscriptPhrase.verdictByTheProjectsRules,
      by,
    ),
    [PermissionTier.defaultProject] => tr(
      TranscriptPhrase.verdictByTheAppsRules,
      by,
    ),
    [PermissionTier.runtime] => tr(TranscriptPhrase.verdictByARuleGranted, by),
    _ => tr(TranscriptPhrase.verdictByTheRulesOf, {
      "verdict": verdict,
      "tiers": tiers
          .map((t) => _tierName(tr, t))
          .join(" ${tr(TranscriptPhrase.and)} "),
    }),
  };
  return switch (source) {
    PermissionSource.rule => where(),
    PermissionSource.classifier =>
      decided == null
          ? tr(TranscriptPhrase.byTheClassifier)
          : tr(TranscriptPhrase.verdictByTheClassifier, by),
    PermissionSource.human => where() ?? verdict,
    PermissionSource.mode => tr(TranscriptPhrase.verdictByTheApproveMode, by),
    PermissionSource.parse => tr(TranscriptPhrase.verdictByTheCommandParse, by),
    PermissionSource.rerun => tr(
      TranscriptPhrase.rerunUnconfinedAfterYouApproved,
    ),
    _ => null,
  };
}

String _tierName(Translation tr, PermissionTier tier) => switch (tier) {
  PermissionTier.chat => tr(TranscriptPhrase.thisChat),
  PermissionTier.project => tr(TranscriptPhrase.theProject),
  PermissionTier.defaultProject => tr(TranscriptPhrase.theApp),
  _ => tier.name,
};

extension PermissionOutcome on ToolResult {
  /// The outcome wording for this run's recorded decision. Null where
  /// nothing was recorded, which is the old-log case and the ungated call's.
  String? permissionOutcome(Translation tr) {
    final wording = _outcomeText(tr, decidedBy, decidedTier, decided);
    if (wording == null) return null;
    // An old log records who decided but not what — the exit code is the
    // only witness there, and it is right except for the banner answers,
    // which the approval part records on its own.
    if (decided == null && returnCode != 0) return null;
    return wording;
  }
}
