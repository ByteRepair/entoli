import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/formatting.dart" show nonBlank;
import "package:entoli_core/model/settings/setting.dart" show Setting;
import "package:entoli_core/model/assistant_view.dart";
import "package:entoli_core/model/models.dart" show ModelChoice;
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/voice_model.dart";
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

/// Settings > Voice: the model that holds voice mode's conversation, or those
/// that do it between them, picked on the same catalog page as every other
/// model, and where Android's assistant gesture lands. Downloading is Settings > On-device's.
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
    final plan = ref.watch(voicePlanProvider);
    final alone = plan is SpeechToSpeechPlan;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr.chat.voiceMode,
          description: context.tr.settings.whatListensAndWhatSpeaks,
        ),
        _VoicePicker(
          label: context.tr.settings.speechToSpeechModel,
          role: ModelRole.speechToSpeech,
          off: context.tr.settings.voiceModeUsesTheModels,
          choice: voiceSpeechToSpeechChoice(settings),
          onChanged: notifier.setVoiceSpeechToSpeech,
        ),
        const _SpeechToSpeechVoiceField(),
        EnabledRows(
          enabled: !alone,
          child: _VoicePicker(
            label: context.tr.settings.conversationModel,
            // It hands work over through a tool.
            role: ModelRole.agent,
            off: context.tr.settings.withoutOneYouAndThe,
            choice: voiceConversationChoice(settings),
            onChanged: notifier.setVoiceConversation,
          ),
        ),
        // Where neither a download nor a provider can listen, the system's
        // engine is the only answer, and a picker of one says nothing. A
        // speech-to-speech model hears for itself; the speech model below is
        // still what reads a message out.
        if (voice.hasModelCatalog)
          EnabledRows(
            enabled: !alone,
            child: _VoicePicker(
              label: context.tr.settings.recognitionModel,
              role: ModelRole.transcription,
              off: context.tr.settings.nothingToListenWithVoice,
              choice: voiceRecognitionChoice(settings),
              onChanged: notifier.setVoiceRecognition,
            ),
          ),
        _VoicePicker(
          label: context.tr.settings.speechModel,
          role: ModelRole.speech,
          off: context.tr.settings.nothingToSpeakWithReplies,
          choice: voiceSpeechChoice(settings),
          onChanged: notifier.setVoiceSpeech,
        ),
        const _SpeakerField(),
        const _VoiceNameField(),
        const _LanguageField(),
        // For a room where listening the whole time does not work. It
        // replaces Mute with Talk: the same promise about the microphone,
        // made the other way round.
        // Without a picker, the system's engine always listens.
        EnabledRows(
          enabled:
              alone ||
              !voice.hasModelCatalog ||
              voiceRecognitionChoice(settings).modelId != null,
          child: ScopedSwitch(
            setting: SettingKeys.voicePushToTalk,
            at: _app,
            title: context.tr.settings.touchToSpeak,
            subtitle: context.tr.settings.openTheMicrophoneOnlyWhile,
          ),
        ),
        if (plan != null)
          mutedParagraph(context, switch (plan) {
            SpeechToSpeechPlan() => context.tr.settings.voiceModeIsALive,
            ConversationPlan() => context.tr.settings.voiceModeIsAConversation,
            TurnsPlan() => context.tr.settings.voiceModeTakesTurns,
          }),
        if (voice.hasEngineInstalls) const _MissingEngines(),
      ],
    );
  }
}

/// One half's picker. No provider recommends a voice model, so no Default
/// entry.
class _VoicePicker extends StatelessWidget {
  const _VoicePicker({
    required this.label,
    required this.role,
    required this.off,
    required this.choice,
    required this.onChanged,
  });

  final String label;
  final ModelRole role;
  final String off;
  final ModelChoice choice;
  final Future<void> Function(ModelChoice) onChanged;

  @override
  Widget build(BuildContext context) => LabelledField(
    label: label,
    child: ModelPicker(
      role: role,
      nullLabel: context.tr.common.none,
      defaultOf: (_) => null,
      helperOffText: off,
      choice: choice,
      onChanged: (choice) => guarded(context, () => onChanged(choice)),
    ),
  );
}

/// The voice a speech-to-speech model answers in: one of those its provider
/// documents, or the provider's own name for one typed where it documents none.
class _SpeechToSpeechVoiceField extends ConsumerWidget {
  const _SpeechToSpeechVoiceField();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(pickedSpeechToSpeechProvider);
    if (model == null) return const SizedBox.shrink();
    final scope = scopeOf(ref, _app);
    final picked = scope.resolve(SettingKeys.voiceSpeechToSpeechVoice);
    if (model.voices.isNotEmpty) {
      return InstalledPicker(
        label: context.tr.settings.speechToSpeechVoice,
        description: context.tr.settings.itHearsYouAndAnswers,
        none: context.tr.settings.theModelsDefault,
        value: picked,
        options: {
          for (final voice in {...model.voices, ?picked}) voice: voice,
        },
        onPick: (voice) => guarded(
          context,
          () => scope.write(SettingKeys.voiceSpeechToSpeechVoice, voice),
        ),
      );
    }
    return _TypedVoiceRow(
      setting: SettingKeys.voiceSpeechToSpeechVoice,
      label: context.tr.settings.speechToSpeechVoice,
      unset: context.tr.settings.theModelsDefault,
      subtitle: context.tr.settings.itHearsYouAndAnswers,
    );
  }
}

/// A voice by the name its provider gives it, typed.
class _TypedVoiceRow extends ConsumerWidget {
  const _TypedVoiceRow({
    required this.setting,
    required this.label,
    required this.unset,
    required this.subtitle,
    this.trailing,
  });

  final Setting<String> setting;
  final String label;

  /// What is shown where none is named.
  final String unset;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, _app);
    final name = scope.resolve(setting);
    return PromptedRow(
      label: label,
      shown: name ?? unset,
      subtitle: subtitle,
      initial: name ?? "",
      hint: context.tr.settings.asTheProviderNamesIt,
      allowBlank: true,
      reset: scope.resetOf(
        setting,
        title: label,
        write: (voice) => guarded(context, () => scope.write(setting, voice)),
      ),
      onSaved: (text) => scope.write(setting, nonBlank(text)),
      trailing: trailing,
    );
  }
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

/// The provider's name for the voice its speech model reads in. Free text:
/// models.dev lists no voices, and each provider names its own.
class _VoiceNameField extends ConsumerWidget {
  const _VoiceNameField();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(pickedSpeechProvider)?.namesVoices != true) {
      return const SizedBox.shrink();
    }
    return _TypedVoiceRow(
      setting: SettingKeys.voiceSpeechVoice,
      label: context.tr.chat.voice,
      unset: context.tr.settings.noneSent,
      subtitle: context.tr.settings.theProvidersOwnNameFor,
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
