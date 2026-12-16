import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/assistant_view.dart";
import "package:entoli_core/model/model_capability.dart" show voiceAmong;
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/voice_style.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";

import "../../app/settings/model_roles.dart" show ModelSlot;
import "../../app/settings/scope.dart";
import "../../app/voice/talk_style.dart";
import "../../app/voice/voice_models.dart";
import "../../app/voice/voice_slots.dart";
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
    final tr = context.tr.settings;
    // Where neither a download nor a provider can listen, the system's engine
    // is the only answer, and a picker of one says nothing.
    final picksRecognition = voice.hasModelCatalog;
    final recognition = [
      if (picksRecognition)
        _VoicePicker(
          label: tr.recognitionModel,
          role: ModelRole.transcription,
          off: tr.nothingToListenWithVoice,
          slot: voiceRecognitionSlot,
        ),
    ];
    final speech = [
      _VoicePicker(
        label: tr.speechModel,
        role: ModelRole.speech,
        off: tr.nothingToSpeakWithReplies,
        slot: voiceSpeechSlot,
      ),
      const _SpeakerField(),
      _VoiceField(readingVoiceProvider),
      const _LanguageField(),
    ];
    final recognises =
        !picksRecognition || voiceRecognitionSlot.pick(settings) != null;
    // What the style talks with, whether it has anything to hear with, and
    // what is no part of the conversation there and is set apart.
    final (:fields, :hears, :apart) = switch (settings.voiceStyle) {
      VoiceStyle.turns => (
        fields: [...recognition, ...speech],
        hears: recognises,
        apart: null,
      ),
      VoiceStyle.conversation => (
        fields: [
          _VoicePicker(
            label: tr.talksWithYou,
            // It hands work over through a tool.
            role: ModelRole.agent,
            off: tr.nothingToTalkWithVoice,
            slot: voiceTalkerSlot,
          ),
          ...recognition,
          ...speech,
        ],
        hears: recognises && voiceTalkerSlot.pick(settings) != null,
        apart: null,
      ),
      // It answers in a voice of its own.
      VoiceStyle.realtime => (
        fields: [
          _VoicePicker(
            label: tr.hearsAndAnswersYou,
            role: ModelRole.speechToSpeech,
            off: tr.nothingToTalkWithVoice,
            slot: voiceLiveSlot,
          ),
          _VoiceField(answeringVoiceProvider),
        ],
        hears: voiceLiveSlot.pick(settings) != null,
        apart: [
          SectionHeader(tr.readAloud, description: tr.whatReadsAMessageOut),
          ...speech,
        ],
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(tr.howYouTalk, description: tr.pickHowVoiceModeIsHeld),
        ScopedRadios(
          setting: SettingKeys.voiceStyle,
          at: _app,
          title: tr.howYouTalk,
          options: {
            for (final style in VoiceStyle.values)
              style: (
                name: TalkStyle.of(style).name(context.tr),
                about: TalkStyle.of(style).about(context.tr),
              ),
          },
        ),
        ...fields,
        // For a room where listening the whole time does not work. It
        // replaces Mute with Talk: the same promise about the microphone,
        // made the other way round.
        EnabledRows(
          enabled: hears,
          child: ScopedSwitch(
            setting: SettingKeys.voicePushToTalk,
            at: _app,
            title: tr.touchToSpeak,
            subtitle: tr.openTheMicrophoneOnlyWhile,
          ),
        ),
        ...?apart,
        if (voice.hasEngineInstalls) const _MissingEngines(),
      ],
    );
  }
}

/// Which of a provider's voices is used, by its own name for one: picked from
/// a list where the provider names its voices, the first of them until one
/// is, and typed where it names none. Beside it, a sample read in it.
class _VoiceField extends ConsumerWidget {
  const _VoiceField(this.source);

  /// The voice it sets, null while no model that names its voices is picked.
  final Provider<NamedVoice?> source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final named = ref.watch(source);
    if (named == null) return const SizedBox.shrink();
    final (:setting, :voices, :sample) = named;
    final scope = scopeOf(ref, _app);
    final name = scope.resolve(setting);
    Future<void> write(String? name) => scope.write(setting, name);
    final preview = _PreviewButton(id: setting.key, sample: sample);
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
          write: (name) => guarded(context, () => write(name)),
        ),
        onSaved: (text) => write(text.trim().isEmpty ? null : text.trim()),
        trailing: preview,
      );
    }
    final value = voiceAmong(voices, name);
    return _VoiceDropdown<String>(
      value: value,
      options: {for (final voice in voices) voice: _titled(voice)},
      onPicked: (picked) => guarded(context, () => write(picked)),
      preview: preview,
    );
  }

  /// A provider's lower-case id for a voice, as a name.
  static String _titled(String voice) =>
      voice.isEmpty ? voice : voice[0].toUpperCase() + voice.substring(1);
}

/// A voice out of a list, and beside it a sample read in it.
class _VoiceDropdown<T> extends StatelessWidget {
  const _VoiceDropdown({
    required this.value,
    required this.options,
    required this.onPicked,
    required this.preview,
  });

  final T? value;
  final Map<T, String> options;
  final ValueChanged<T?> onPicked;
  final Widget preview;

  @override
  Widget build(BuildContext context) => LabelledField(
    label: context.tr.chat.voice,
    child: Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<T>(
            key: ValueKey(value),
            isExpanded: true,
            initialValue: value,
            items: [
              for (final MapEntry(:key, :value) in options.entries)
                DropdownMenuItem(value: key, child: Text(value)),
            ],
            onChanged: onPicked,
          ),
        ),
        preview,
      ],
    ),
  );
}

/// The model in one of voice mode's [slot]s.
class _VoicePicker extends ConsumerWidget {
  const _VoicePicker({
    required this.slot,
    required this.label,
    required this.role,
    required this.off,
  });

  final ModelSlot slot;
  final String label;
  final ModelRole role;
  final String off;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.read(appSettingsProvider.notifier);
    return LabelledField(
      label: label,
      child: ModelPicker(
        title: label,
        role: role,
        nullLabel: context.tr.common.none,
        defaultOf: slot.suggested,
        helperOffText: off,
        choice: slot.of(ref.watch(appSettingsProvider)),
        resetTo: () => settings.roleDefault(slot.keys),
        onChanged: (choice) =>
            guarded(context, () => settings.setVoiceModel(slot, choice)),
      ),
    );
  }
}

/// Reading a sample out in a voice, or stopping it. Off with nothing to read
/// it, and saying so.
class _PreviewButton extends ConsumerWidget {
  const _PreviewButton({required this.id, required this.sample});

  /// What the sample is read under, so each button knows its own playing.
  final String id;
  final VoicePick? sample;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(readAloudProvider) == id;
    return IconButton(
      onPressed: sample == null && !playing
          ? null
          : () => readAloud(context, ref, id, previewSpeech, sample: sample),
      icon: Icon(
        playing ? Icons.stop_circle_outlined : Icons.play_circle_outline,
      ),
      tooltip: playing
          ? context.tr.common.stop
          : sample == null
          ? context.tr.settings.nothingReadsASample
          : context.tr.settings.hearThisVoice,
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
    return _VoiceDropdown<int>(
      value: value,
      options: {
        for (var i = 0; i < speakers; i++)
          i: context.tr.settings.voiceN(n: i + 1),
      },
      onPicked: (picked) => guarded(
        context,
        () => scope.write(SettingKeys.voiceSpeaker, picked ?? 0),
      ),
      preview: _PreviewButton(
        id: SettingKeys.voiceSpeaker.key,
        sample: ref.watch(appSettingsProvider.select(readingPick)),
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
