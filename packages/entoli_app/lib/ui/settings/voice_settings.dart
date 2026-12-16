import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/assistant_view.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_capability.dart" show voiceAmong;
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/models.dart" show ModelChoice;
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/voice_style.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";

import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../voice/read_aloud.dart";
import "../widgets/catalog.dart";
import "../widgets/enabled_rows.dart";
import "../widgets/model_picker.dart";
import "../widgets/project_dropdown.dart";
import "../widgets/prompted_row.dart";
import "../widgets/resettable_field.dart";
import "../widgets/section_header.dart";
import "scoped.dart";
import "settings_category.dart";
import "settings_part_page.dart";

const _app = AppAddress();

/// Settings > Voice: how the user talks, then the models that way uses,
/// picked on the same catalog page as every other model, and where Android's
/// assistant gesture lands. Downloading is Settings > On-device's.
class VoiceSettings extends SettingsCategoryPage {
  const VoiceSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.voice;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("voice.voiceMode", _VoiceSection()),
    _AssistantPart(),
  ];
}

/// Where the system's assistant gesture lands, on a platform that has one.
class _AssistantPart extends SettingsSection {
  const _AssistantPart() : super("voice.assistant", const _AssistantSection());

  @override
  bool supported(SettingReader reader) =>
      reader.watch(assistantLaunchProvider).hasGesture;
}

class _VoiceSection extends ConsumerWidget {
  const _VoiceSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voice = ref.watch(voiceProvider);
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final tr = context.tr.settings;
    final style = settings.voiceStyle;
    final speech = [
      _VoicePicker(
        label: tr.speechModel,
        role: ModelRole.speech,
        suggested: suggestedSpeech,
        off: tr.nothingToSpeakWithReplies,
        choice: voiceSpeechChoice(settings),
        onChanged: notifier.setVoiceSpeech,
      ),
      const _SpeakerField(),
      const _VoiceNameField(),
      const _LanguageField(),
    ];
    _VoicePicker recognition({required String off}) => _VoicePicker(
      label: tr.recognitionModel,
      role: ModelRole.transcription,
      suggested: suggestedRecognition,
      off: off,
      choice: voiceRecognitionChoice(settings),
      onChanged: notifier.setVoiceRecognition,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(tr.howYouTalk, description: tr.pickHowVoiceModeIsHeld),
        ScopedRadios(
          setting: SettingKeys.voiceStyle,
          at: _app,
          title: tr.howYouTalk,
          options: {
            VoiceStyle.turns: (
              name: tr.takingTurns,
              about: tr.youSpeakTheAgent,
            ),
            VoiceStyle.conversation: (
              name: tr.aConversation,
              about: tr.aQuickModelTalks,
            ),
            VoiceStyle.realtime: (
              name: tr.realtime,
              about: tr.oneModelHearsYou,
            ),
          },
        ),
        SectionHeader(
          tr.whatItUses,
          description: style == VoiceStyle.realtime
              ? tr.theConversationIsSentTo
              : tr.whatListensAndWhatSpeaks,
        ),
        if (style == VoiceStyle.realtime) ...[
          _VoicePicker(
            label: tr.hearsAndAnswersYou,
            role: ModelRole.speechToSpeech,
            suggested: suggestedLive,
            off: tr.nothingToTalkWithVoice,
            choice: voiceLiveChoice(settings),
            onChanged: notifier.setVoiceLive,
          ),
          const _LiveVoiceField(),
        ],
        if (style == VoiceStyle.conversation)
          _VoicePicker(
            label: tr.talksWithYou,
            // It hands work over through a tool.
            role: ModelRole.agent,
            suggested: LlmProviderConfig.lightDefaultOf,
            off: tr.nothingToTalkWithVoice,
            choice: voiceTalkerChoice(settings),
            onChanged: notifier.setVoiceTalker,
          ),
        // Where neither a download nor a provider can listen, the system's
        // engine is the only answer, and a picker of one says nothing.
        if (style != VoiceStyle.realtime && voice.hasModelCatalog)
          recognition(off: tr.nothingToListenWithVoice),
        if (style != VoiceStyle.realtime) ...speech,
        // For a room where listening the whole time does not work. It
        // replaces Mute with Talk: the same promise about the microphone,
        // made the other way round.
        // Without a picker, the system's engine always listens.
        EnabledRows(
          enabled:
              style == VoiceStyle.realtime ||
              !voice.hasModelCatalog ||
              voiceRecognitionPick(settings) != null,
          child: ScopedSwitch(
            setting: SettingKeys.voicePushToTalk,
            at: _app,
            title: tr.touchToSpeak,
            subtitle: tr.openTheMicrophoneOnlyWhile,
          ),
        ),
        // Realtime hears and answers by itself, so what reads a message out
        // and what dictation listens with are no part of the conversation
        // there, and are set apart.
        if (style == VoiceStyle.realtime) ...[
          SectionHeader(tr.readAloud, description: tr.whatReadsAMessageOut),
          ...speech,
          if (voice.hasModelCatalog) ...[
            SectionHeader(
              tr.dictation,
              description: tr.whatWritesDownYourWords,
            ),
            recognition(off: tr.nothingToDictateWith),
          ],
        ],
        if (voice.hasEngineInstalls) const _MissingEngines(),
      ],
    );
  }
}

/// The voice a speech-to-speech model answers in.
class _LiveVoiceField extends ConsumerWidget {
  const _LiveVoiceField();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(pickedLiveVoiceProvider);
    if (live == null) return const SizedBox.shrink();
    return _NamedVoiceField(
      setting: SettingKeys.voiceLiveVoice,
      voices: live.voices,
    );
  }
}

/// Which of a provider's voices is used, by its own name for one: picked from
/// a list where the provider names its voices, the first of them until one
/// is, and typed where it names none.
class _NamedVoiceField extends ConsumerWidget {
  const _NamedVoiceField({
    required this.setting,
    required this.voices,
    this.trailing,
  });

  final Setting<String> setting;
  final List<String> voices;
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, _app);
    final name = scope.resolve(setting);
    Future<void> write(String? voice) => scope.write(setting, voice);
    if (voices.isEmpty) {
      return PromptedRow(
        label: context.tr.chat.voice,
        shown: name ?? context.tr.settings.noneSent,
        subtitle: context.tr.settings.theProvidersOwnNameFor,
        initial: name ?? "",
        hint: context.tr.settings.asTheProviderNamesIt,
        allowBlank: true,
        reset: scope.resetOf(
          setting,
          title: context.tr.chat.voice,
          write: (voice) => guarded(context, () => write(voice)),
        ),
        onSaved: (text) => write(text.trim().isEmpty ? null : text.trim()),
        trailing: trailing,
      );
    }
    final value = voiceAmong(voices, name);
    return LabelledField(
      label: context.tr.chat.voice,
      child: Row(
        children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              key: ValueKey(value),
              isExpanded: true,
              initialValue: value,
              items: [
                for (final voice in voices)
                  DropdownMenuItem(value: voice, child: Text(_titled(voice))),
              ],
              onChanged: (picked) => guarded(context, () => write(picked)),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  /// A provider's lower-case id for a voice, as a name.
  static String _titled(String voice) =>
      voice.isEmpty ? voice : voice[0].toUpperCase() + voice.substring(1);
}

/// One of voice mode's pickers. Its Default entries are the models each
/// provider suggests for it.
class _VoicePicker extends StatelessWidget {
  const _VoicePicker({
    required this.label,
    required this.role,
    required this.suggested,
    required this.off,
    required this.choice,
    required this.onChanged,
  });

  final String label;
  final ModelRole role;
  final String? Function(LlmProviderConfig) suggested;
  final String off;
  final ModelChoice choice;
  final Future<void> Function(ModelChoice) onChanged;

  @override
  Widget build(BuildContext context) => LabelledField(
    label: label,
    child: ModelPicker(
      role: role,
      nullLabel: context.tr.common.none,
      defaultOf: suggested,
      helperOffText: off,
      choice: choice,
      onChanged: (choice) => guarded(context, () => onChanged(choice)),
    ),
  );
}

/// Reading a sample out in the picked voice, or stopping it.
class _PreviewButton extends ConsumerWidget {
  const _PreviewButton({this.enabled = true});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(readAloudProvider) == previewId;
    return IconButton(
      onPressed: enabled
          ? () => readAloud(context, ref, previewId, previewSpeech)
          : null,
      icon: Icon(
        playing ? Icons.stop_circle_outlined : Icons.play_circle_outline,
      ),
      tooltip: playing
          ? context.tr.common.stop
          : context.tr.settings.hearThisVoice,
    );
  }
}

/// The voice a provider's speech model reads in.
class _VoiceNameField extends ConsumerWidget {
  const _VoiceNameField();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speech = ref.watch(pickedSpeechProvider);
    if (speech == null || !speech.namesVoices) return const SizedBox.shrink();
    return _NamedVoiceField(
      setting: SettingKeys.voiceSpeechVoice,
      voices: speech.voices,
      trailing: _PreviewButton(enabled: ref.watch(speechReadyProvider)),
    );
  }
}

/// What to do when the device has no engine for one half of voice mode: an
/// empty picker is otherwise a dead end with nothing saying it is one install
/// away from working.
///
/// Recognition's half is a setting as often as an install: the framework
/// gives a recognizer the microphone only where it is the system's
/// voice-input service, so a downloaded-but-unset recognizer reads here as a
/// missing one, and is named as the same thing to do about it.
class _MissingEngines extends ConsumerWidget {
  const _MissingEngines();

  static final _rhVoice = Uri.parse(
    "https://f-droid.org/packages/com.github.olga_yakovleva.rhvoice.android/",
  );
  static final _futo = Uri.parse("https://voiceinput.futo.tech/");

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installed = ref.watch(installedVoiceModelsProvider);
    final hears = installed.contains(nativeRecognition.id);
    final speaks = installed.contains(nativeSpeech.id);
    if (hears && speaks) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!hears)
            mutedParagraph(
              context,
              context.tr.settings.thisDeviceHasNothingToHear,
            ),
          if (!speaks)
            mutedParagraph(
              context,
              context.tr.settings.thisDeviceHasNothingToSpeak,
            ),
          const SizedBox(height: 8),
          if (!speaks)
            _EngineLink(
              label: context.tr.settings.rHVoiceSpeechSynthesis,
              url: _rhVoice,
            ),
          if (!hears)
            _EngineLink(
              label: context.tr.settings.futoVoiceInputSpeechRecognition,
              url: _futo,
            ),
        ],
      ),
    );
  }
}

class _EngineLink extends ConsumerWidget {
  const _EngineLink({required this.label, required this.url});

  final String label;
  final Uri url;

  @override
  Widget build(BuildContext context, WidgetRef ref) => TextButton(
    style: TextButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      alignment: Alignment.centerLeft,
    ),
    onPressed: () => ref.read(linkOpenerProvider).open(context, url),
    child: Text(label),
  );
}

/// Which of a speech model's voices is used.
class _SpeakerField extends ConsumerWidget {
  const _SpeakerField();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Nothing picked, a provider's, or the system synthesiser — whose voice
    // is set in the OS, so there is no list of them here to offer.
    final speakers = ref.watch(pickedSpeechProvider)?.speakers ?? 0;
    if (speakers == 0) return const SizedBox.shrink();
    // Otherwise drawn even where the model has one voice: a field that came
    // and went with the model above would make picking one change the page.
    final scope = scopeOf(ref, _app);
    final value = scope
        .resolve(SettingKeys.voiceSpeaker)!
        .clamp(0, speakers - 1);
    return LabelledField(
      label: context.tr.chat.voice,
      child: Row(
        children: [
          Expanded(
            child: DropdownButtonFormField<int>(
              key: ValueKey(value),
              isExpanded: true,
              initialValue: value,
              items: [
                for (var i = 0; i < speakers; i++)
                  DropdownMenuItem(
                    value: i,
                    child: Text(context.tr.settings.voiceN(n: i + 1)),
                  ),
              ],
              onChanged: (picked) => guarded(
                context,
                () => scope.write(SettingKeys.voiceSpeaker, picked ?? 0),
              ),
            ),
          ),
          const _PreviewButton(),
        ],
      ),
    );
  }
}

/// Which language the device's own engines are asked to hear and speak in:
/// the question [_SpeakerField] answers for a downloaded model, so the two
/// never draw together. Nothing is drawn where the device names no languages.
class _LanguageField extends ConsumerWidget {
  const _LanguageField();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final native =
        ref.watch(pickedRecognitionProvider)?.systemEngine == true ||
        ref.watch(pickedSpeechProvider)?.systemEngine == true;
    if (!native) return const SizedBox.shrink();
    final offered = ref.watch(systemVoiceLanguagesProvider).value ?? const [];
    if (offered.isEmpty) return const SizedBox.shrink();
    final scope = scopeOf(ref, _app);
    final picked = scope.resolve(SettingKeys.voiceLanguage);
    return InstalledPicker(
      label: context.tr.settings.language,
      none: context.tr.settings.deviceLanguage,
      value: picked,
      options: {
        for (final language in offered) language.tag: language.name,
        // A settings file carried off another phone names a language this
        // one has no entry for, kept and named by its tag: the phone it came
        // from is the one that knows what it meant.
        if (picked != null && !offered.any((l) => l.tag == picked))
          picked: picked,
      },
      onPick: (tag) =>
          guarded(context, () => scope.write(SettingKeys.voiceLanguage, tag)),
    );
  }
}

/// Where the system's assistant gesture lands: which project the new chat
/// belongs to, and which view opens on it. Android's only: the settings are
/// the app's everywhere, but only a platform that can be the assistant has an
/// answer to them.
class _AssistantSection extends ConsumerWidget {
  const _AssistantSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, _app);
    void setProject(String? project) => guarded(
      context,
      () => scope.write(SettingKeys.assistantProject, project),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr.settings.assistant,
          description: context.tr.settings.androidsAssistantGestureOpensEntoli,
        ),
        ProjectDropdown(
          value: scope.resolve(SettingKeys.assistantProject),
          onChanged: setProject,
          reset: scope.resetOf(
            SettingKeys.assistantProject,
            title: context.tr.shell.project,
            write: setProject,
          ),
        ),
        ScopedChoice(
          setting: SettingKeys.assistantView,
          at: _app,
          title: context.tr.settings.opens,
          options: {
            for (final view in AssistantView.values)
              view: view.label.said(context.tr),
          },
        ),
      ],
    );
  }
}
