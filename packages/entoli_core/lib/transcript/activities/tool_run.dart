import "dart:convert";

import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../model/config.dart" show instructionBlockHeader;
import "../../model/l10n/translation.dart";
import "../../model/models.dart";
import "../../model/tool_arg.dart";
import "../reader.dart" show SettingReader;
import "../activity.dart";
import "../host.dart";
import "../translation.dart";

/// How one tool's calls are shown: an [Activity] plus what the approval banner
/// asks. One class per tool that shows anything of its own; every other tool
/// gets the defaults. A call is matched by the name the log recorded, so a
/// mirrored or old chat shows whatever this device offers.
abstract class ToolActivity extends Activity {
  const ToolActivity();

  /// The tool's name, as the log records it.
  String get tool;

  /// The approval banner's icon and question for a call of this tool.
  (TranscriptGlyph, String) approval(Translations tr) =>
      (TranscriptGlyph.shield, tr.transcript.allowTool(tool: tool));

  /// The argument set apart as the command the call ran.
  String? get commandArg => null;

  /// The detail's title, where the tool's name is not it.
  String? title(Run run, Translations tr) => null;

  DetailStatus? status(Run run, Translations tr) => null;

  /// The label in place of the tool's name, where the call said what it was
  /// doing.
  String? summary(Run run, Translations tr) => null;

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final tr = reader.tr;
    final name = run.call?.name;
    final result = run.result;
    final outcome = result?.permissionOutcome(tr);
    final said =
        summary(run, tr) ??
        switch ((name, result)) {
          (null, null) => tr.transcript.usingTool,
          (null, _) => tr.transcript.usedToolLabel,
          (final name?, null) => tr.transcript.usingToolName(name: name),
          (final name?, _) => tr.transcript.usedToolName(name: name),
        };
    return LabelNode(
      this,
      run,
      glyph: TranscriptGlyph.terminal,
      text: name == null || outcome == null
          ? said
          : tr.transcript.saidOutcome(outcome: outcome, said: said),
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
      title: title(run, tr) ?? call?.name ?? tr.transcript.tool,
      glyph: TranscriptGlyph.terminal,
      command: arg == null ? null : stringArg(call?.argumentsJson, arg),
      status: status(run, tr),
      actions: liveCallActions(reader, run),
      sections: [
        ...runSections(tr, call, result, printing: run.printing, besides: arg),
        if (result != null && result.violations.isNotEmpty)
          DetailSection(
            label: tr.transcript.sandbox,
            body: DetailOutput(result.violations.join("\n")),
            isError: true,
          ),
      ],
    );
  }
}

/// What the user may do to [run]'s call while the chat is waiting on it,
/// besides stopping the turn: stop it, or let it run on in the background.
/// Read from the chat's [CallControls], so a call that has ended offers
/// nothing, and one nothing here can act on offers nothing either.
List<DetailAction> liveCallActions(SettingReader reader, Run run) {
  final callId = run.callId;
  if (callId == null) return const [];
  final tr = reader.tr;
  final controls = reader.watch(
    reader
        .read(transcriptHostProvider)
        .view(run.chatId)
        .select((v) => v.actions[callId]),
  );
  if (controls == null) return const [];
  return [
    if (controls.canStop)
      DetailAction(
        label: tr.common.stop,
        run: (handOff) => handOff.attempt(controls.stop),
      ),
    if (controls.canBackground)
      DetailAction(
        label: tr.transcript.runInBackground,
        run: (handOff) => handOff.attempt(() async {
          await controls.background();
        }),
      ),
  ];
}

/// A tool run no tool claims: a result whose call is gone, or a tool this
/// build has no class for.
final class GenericToolActivity extends ToolActivity {
  const GenericToolActivity(this.tool);

  @override
  final String tool;
}

/// The sections of a tool run's detail. Output is cut below the
/// rendered-instructions header a nested read appended, at the last occurrence
/// since the block is appended at the tail: the detail says what the file held,
/// and the instructions block lives in its own record's detail. [printing]
/// stands in for output not returned yet; [besides] is drawn above as the
/// command, and left out here.
List<DetailSection> runSections(
  Translations tr,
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
      label: tr.transcript.arguments,
      body: DetailOutput.of(_argsBesides(call, besides)),
    ),
    DetailSection(label: tr.transcript.output, body: DetailOutput.of(shown)),
    DetailSection(
      label: tr.transcript.error,
      body: DetailOutput.of(result?.exceptionInfo),
      isError: true,
    ),
    DetailSection(
      label: tr.transcript.outcome,
      body: DetailOutput.of(result?.permissionOutcome(tr)),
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

/// What a recorded decision reads as, on a label and in its detail's Outcome
/// section — one helper so they cannot disagree. Null where the result carries
/// none, as for a log from before the field existed and an ungated call.
String? _outcomeText(
  Translations tr,
  PermissionSource? source,
  List<PermissionTier> tiers,
  PermissionDecision? decided,
) {
  final verdict = decided == PermissionDecision.deny
      ? tr.transcript.deniedLower
      : tr.transcript.allowed;
  String? where() => switch (tiers) {
    [] => null,
    [PermissionTier.once] => tr.transcript.verdictByYou(verdict: verdict),
    [PermissionTier.chat] => tr.transcript.verdictByThisChatsRules(
      verdict: verdict,
    ),
    [PermissionTier.project] => tr.transcript.verdictByTheProjectsRules(
      verdict: verdict,
    ),
    [PermissionTier.defaultProject] => tr.transcript.verdictByTheAppsRules(
      verdict: verdict,
    ),
    [PermissionTier.runtime] => tr.transcript.verdictByARuleGranted(
      verdict: verdict,
    ),
    _ => tr.transcript.verdictByTheRulesOf(
      tiers: tiers.map((t) => _tierName(tr, t)).join(" ${tr.transcript.and} "),
      verdict: verdict,
    ),
  };
  return switch (source) {
    PermissionSource.rule => where(),
    PermissionSource.classifier =>
      decided == null
          ? tr.transcript.byTheClassifier
          : tr.transcript.verdictByTheClassifier(verdict: verdict),
    PermissionSource.human => where() ?? verdict,
    PermissionSource.mode => tr.transcript.verdictByTheApproveMode(
      verdict: verdict,
    ),
    PermissionSource.parse => tr.transcript.verdictByTheCommandParse(
      verdict: verdict,
    ),
    PermissionSource.sandbox => tr.transcript.verdictByTheSandbox(
      verdict: verdict,
    ),
    PermissionSource.rerun => tr.transcript.rerunUnconfinedAfterYouApproved,
    _ => null,
  };
}

String _tierName(Translations tr, PermissionTier tier) => switch (tier) {
  PermissionTier.chat => tr.transcript.thisChat,
  PermissionTier.project => tr.transcript.theProject,
  PermissionTier.defaultProject => tr.transcript.theApp,
  _ => tier.name,
};

extension PermissionOutcome on ToolResult {
  /// The outcome wording for this run's recorded decision.
  String? permissionOutcome(Translations tr) {
    final wording = _outcomeText(tr, decidedBy, decidedTier, decided);
    if (wording == null) return null;
    // An old log records who decided but not what — the exit code is the
    // only witness there, and it is right except for the banner answers,
    // which the approval part records on its own.
    if (decided == null && returnCode != 0) return null;
    return wording;
  }
}
