import "package:path/path.dart" as p;

import "../../agent/integrations/catalog.dart" show integrationLabel;
import "../../model/config.dart" show instructionFileName;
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
/// each file sat, never what the files said. A read with notices is drawn as
/// a warning when some content went in, and as an error when none did.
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
    final part = run.part! as InstructionsPart;
    final files = part.files;
    final notices = part.notices;
    if (notices.isNotEmpty) {
      return LabelNode(
        this,
        run,
        glyph: TranscriptGlyph.warning,
        text: _noticeLabel(tr, notices),
        isError: files.isEmpty,
        isWarning: files.isNotEmpty,
      );
    }
    return LabelNode(
      this,
      run,
      glyph: TranscriptGlyph.file,
      text: switch (files) {
        [final only] => tr.transcript.readName(name: _basenameOf(only.path)),
        final several => tr.transcript.readNInstructionFiles(n: several.length),
      },
    );
  }

  @override
  ActivityDetail detail(SettingReader reader, Run run) {
    final part = run.part! as InstructionsPart;
    return ActivityDetail(
      title: reader.tr.transcript.instructions,
      glyph: part.notices.isEmpty
          ? TranscriptGlyph.file
          : part.files.isEmpty
          ? TranscriptGlyph.error
          : TranscriptGlyph.warning,
      sections: [
        for (final ref in part.files)
          DetailSection(
            label: instructionKindPhrase(ref.kind).said(reader.tr),
            body: ref.path,
          ),
        for (final notice in part.notices)
          DetailSection(
            label: instructionOutcomePhrase(notice.outcome).said(reader.tr),
            body: notice.path,
          ),
      ],
    );
  }
}

String _noticeLabel(Translations tr, List<InstructionNotice> notices) {
  final sized = notices.any(
    (notice) => notice.outcome != InstructionOutcome.skippedOverBudget,
  );
  if (notices.length > 1) {
    return sized
        ? tr.transcript.instructionFilesTooLarge(n: notices.length)
        : tr.transcript.instructionFilesOverBudget(n: notices.length);
  }
  final name = _basenameOf(notices.single.path);
  return sized
      ? tr.transcript.instructionFileTooLarge(name: name)
      : tr.transcript.instructionFileOverBudget(name: name);
}

/// What the user and the voice said that went to the agent with a spoken say.
/// It holds what it is drawn from, being about a message and no part of one.
final class VoiceContextActivity extends Activity {
  const VoiceContextActivity(this.context);

  final List<VoiceExchange> context;

  @override
  ActivityNode node(SettingReader reader, Run run) => LabelNode(
    this,
    run,
    glyph: TranscriptGlyph.voice,
    text: reader.tr.transcript.transcriptContext,
  );

  @override
  ActivityDetail detail(SettingReader reader, Run run) {
    final tr = reader.tr.transcript;
    return ActivityDetail(
      title: tr.transcriptContext,
      glyph: TranscriptGlyph.voice,
      sections: [
        for (final VoiceExchange(:heard, :said) in context) ...[
          if (heard.isNotEmpty) DetailSection(label: tr.you, body: heard),
          if (said.isNotEmpty) DetailSection(label: tr.voice, body: said),
        ],
      ],
    );
  }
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

  String _answer(Translations tr, ApprovalPart part) => switch (part.answer) {
    "asked" => tr.transcript.askedNeverAnswered,
    "allow" => tr.transcript.allowed,
    "alwaysAllowChat" => tr.transcript.allowedAlwaysInThisChat,
    "alwaysAllowProject" => tr.transcript.allowedAlwaysInThisProject,
    "deny" => tr.transcript.deniedLower,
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
          ? tr.transcript.permissionToolAnswer(
              answer: answer,
              tool: part.toolName,
            )
          : tr.transcript.permissionToolAnswerClause(
              answer: answer,
              clause: clause,
              tool: part.toolName,
            ),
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
      title: tr.transcript.permission,
      glyph: TranscriptGlyph.shield,
      mono: true,
      sections: [
        DetailSection(label: part.toolName, body: part.argumentsText),
        if (part.deniedDirs.isNotEmpty)
          DetailSection(
            label: tr.transcript.sandboxDirsGranted,
            body: part.deniedDirs.join("\n"),
          ),
        DetailSection(label: tr.transcript.answer, body: _answer(tr, part)),
        if (outcome != null)
          DetailSection(label: tr.transcript.outcome, body: outcome),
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
      label: title.isEmpty ? reader.tr.transcript.viewArtifact : title,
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
      label: title.isEmpty ? reader.tr.transcript.installSkill : title,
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
      label: tr.transcript.switchOnName(
        name: integrationLabel(request).said(tr),
      ),
      detail: request.reason,
      isSpent: run.answered,
      outcome: switch (run.answer) {
        null => null,
        IntegrationAnswer.allowed => tr.transcript.accepted,
        IntegrationAnswer.cancelled ||
        IntegrationAnswer.refused => tr.transcript.denied,
      },
      opens: (handOff) => handOff.enableIntegration(run.chatId, request),
    );
  }
}

/// The directory grant: its banner is the whole grant.
final class AddDirectoryActivity extends ToolActivity {
  const AddDirectoryActivity();

  @override
  String get tool => addDirectoryName;

  @override
  (TranscriptGlyph, String) approval(Translations tr) =>
      (TranscriptGlyph.folderAdd, tr.transcript.letTheAgentWriteHere);
}
