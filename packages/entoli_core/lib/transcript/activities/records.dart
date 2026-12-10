import "package:path/path.dart" as p;

import "../../agent/integrations/catalog.dart" show integrationLabel;
import "../../model/config.dart" show instructionFileName;
import "../../model/artifact.dart";
import "../../model/integration_request.dart";
import "../../model/l10n/phrases.dart";
import "../../model/l10n/translation.dart";
import "../../model/models.dart";
import "../../model/permission.dart";
import "../reader.dart" show SettingReader;
import "../activity.dart";
import "../translation.dart";
import "tool_run.dart";

/// The instruction files a turn was the first to read into the model's
/// context — the up-front `AGENTS.md` load, or a nested one a file read
/// pulled in. One label per read; the detail says what was read and where
/// each file sat, never what the files said.
final class InstructionsActivity extends Activity {
  const InstructionsActivity();

  /// Important like a permission: it changed what the model is working
  /// from, it happens at most once per file, and a collapse would hide the
  /// one moment the turn grew.
  @override
  bool important(Run run) => true;

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final tr = reader.tr;
    final files = (run.part! as InstructionsPart).files;
    return LabelNode(
      this,
      run,
      glyph: TranscriptGlyph.file,
      text: switch (files) {
        [final only] => tr(TranscriptPhrase.readName, {
          "name": _basenameOf(only.path),
        }),
        final several => tr(TranscriptPhrase.readNInstructionFiles, {
          "n": several.length,
        }),
      },
    );
  }

  @override
  ActivityDetail detail(SettingReader reader, Run run) => ActivityDetail(
    title: reader.tr(TranscriptPhrase.instructions),
    glyph: TranscriptGlyph.file,
    sections: [
      for (final ref in (run.part! as InstructionsPart).files)
        DetailSection(
          label: reader.tr(instructionKindPhrase(ref.kind)),
          body: ref.path,
        ),
    ],
  );
}

/// The bare name where it is an instruction file proper, the path when it
/// is anything else — a nested one is clearer as where it sits.
String _basenameOf(String path) =>
    p.basename(path) == instructionFileName ? instructionFileName : path;

/// A permission banner the turn raised, once it is history: what was asked
/// and what was answered, read off the recorded part and the result the call
/// produced. "asked" without an answer is a turn that ended with the banner
/// up, which the deny-on-end recorded instead.
final class ApprovalActivity extends Activity {
  const ApprovalActivity();

  /// The user's own decision; a run of them collapsed behind a toggle the
  /// reader will never expand.
  @override
  bool important(Run run) => true;

  String _answer(Translation tr, ApprovalPart part) => switch (part.answer) {
    "asked" => tr(TranscriptPhrase.askedNeverAnswered),
    "allow" => tr(TranscriptPhrase.allowed),
    "alwaysAllowChat" => tr(TranscriptPhrase.allowedAlwaysInThisChat),
    "alwaysAllowProject" => tr(TranscriptPhrase.allowedAlwaysInThisProject),
    "deny" => tr(TranscriptPhrase.deniedLower),
    _ => part.answer,
  };

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final tr = reader.tr;
    final part = run.part! as ApprovalPart;
    // Raw answers, not the mapped wording: "deny" is what the enum records.
    final denied = part.answer == "deny" || part.answer == "asked";
    // The outcome names what stood behind the call's fate, the answer what
    // was pressed: on an "always" answer the two say the same thing, and a
    // re-prompt's result records the rerun the answer went on to, which the
    // first banner must not wear.
    final clause = switch (part.answer) {
      "alwaysAllowChat" || "alwaysAllowProject" || "asked" => null,
      _ when part.deniedDirs.isNotEmpty => null,
      _ => run.result?.permissionOutcome(tr),
    };
    final answer = _answer(tr, part);
    return LabelNode(
      this,
      run,
      glyph: denied
          ? TranscriptGlyph.permissionDenied
          : TranscriptGlyph.permissionGranted,
      text: clause == null
          ? tr(TranscriptPhrase.permissionToolAnswer, {
              "tool": part.toolName,
              "answer": answer,
            })
          : tr(TranscriptPhrase.permissionToolAnswerClause, {
              "tool": part.toolName,
              "answer": answer,
              "clause": clause,
            }),
      isError: denied,
      markError: false,
    );
  }

  @override
  ActivityDetail detail(SettingReader reader, Run run) {
    final tr = reader.tr;
    final part = run.part! as ApprovalPart;
    final outcome = run.result?.permissionOutcome(tr);
    return ActivityDetail(
      title: tr(TranscriptPhrase.permission),
      glyph: TranscriptGlyph.shield,
      mono: true,
      sections: [
        DetailSection(label: part.toolName, body: part.argumentsText),
        if (part.deniedDirs.isNotEmpty)
          DetailSection(
            label: tr(TranscriptPhrase.sandboxDirsGranted),
            body: part.deniedDirs.join("\n"),
          ),
        DetailSection(
          label: tr(TranscriptPhrase.answer),
          body: _answer(tr, part),
        ),
        if (outcome != null)
          DetailSection(label: tr(TranscriptPhrase.outcome), body: outcome),
      ],
    );
  }
}

/// An `artifact` call, once it is history: a card the user taps to open the
/// page the model rendered. Output the user came for rather than activity,
/// so a card and not a label, and important. Its identity is in its part.
final class ArtifactActivity extends Activity {
  const ArtifactActivity();

  @override
  bool important(Run run) => true;

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final ArtifactPart(:artifactId, :entryFile, :title) =
        run.part! as ArtifactPart;
    return OutputNode(
      this,
      run,
      kind: OutputKind.artifact,
      label: title.isEmpty ? reader.tr(TranscriptPhrase.viewArtifact) : title,
      opens: (handOff) => handOff.openArtifact(
        run.chatId,
        artifactId,
        entryFile: entryFile,
        title: title,
      ),
    );
  }
}

/// A `create_skill` call, once it is history: a card the user taps to review
/// and install the skill the model drafted. Important the way an artifact
/// is, for the same reason.
final class SkillInstallActivity extends Activity {
  const SkillInstallActivity();

  @override
  bool important(Run run) => true;

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final SkillInstallPart(:installId, :title) = run.part! as SkillInstallPart;
    return OutputNode(
      this,
      run,
      kind: OutputKind.skill,
      label: title.isEmpty ? reader.tr(TranscriptPhrase.installSkill) : title,
      opens: (handOff) => handOff.installSkill(run.chatId, installId),
    );
  }
}

/// An agent asking to switch an integration on: a card the user taps to
/// answer, its second line the agent's reason. Important, being a question
/// the turn ended on. Once answered it is spent, and says what it came to.
final class IntegrationRequestActivity extends Activity {
  const IntegrationRequestActivity();

  @override
  bool important(Run run) => true;

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final tr = reader.tr;
    final request = run.part! as IntegrationRequestPart;
    return OutputNode(
      this,
      run,
      kind: OutputKind.integration,
      label: tr(TranscriptPhrase.switchOnName, {
        "name": tr(integrationLabel(request)),
      }),
      detail: request.reason,
      isSpent: run.answered,
      outcome: switch (run.answer) {
        null => null,
        IntegrationAnswer.allowed => tr(TranscriptPhrase.accepted),
        IntegrationAnswer.cancelled ||
        IntegrationAnswer.refused => tr(TranscriptPhrase.denied),
      },
      opens: (handOff) => handOff.enableIntegration(run.chatId, request),
    );
  }
}

/// The `integration_enable` call itself; its card is the part's.
final class IntegrationEnableToolActivity extends ToolActivity {
  const IntegrationEnableToolActivity();

  @override
  String get tool => integrationEnableName;

  @override
  String spoken(Translation tr) => tr(TranscriptPhrase.askedToSwitchOnAn);
}

/// The `artifact` call itself; its card is the part's.
final class ArtifactToolActivity extends ToolActivity {
  const ArtifactToolActivity();

  @override
  String get tool => artifactToolName;

  @override
  String spoken(Translation tr) => tr(TranscriptPhrase.madeAnArtifact);
}

/// The directory grant: its banner is the whole grant.
final class AddDirectoryActivity extends ToolActivity {
  const AddDirectoryActivity();

  @override
  String get tool => addDirectoryName;

  @override
  (TranscriptGlyph, String) approval(Translation tr) =>
      (TranscriptGlyph.folderAdd, tr(TranscriptPhrase.letTheAgentWriteHere));
}
