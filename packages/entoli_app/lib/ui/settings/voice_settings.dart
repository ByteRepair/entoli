import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/assistant_view.dart";
import "package:entoli_core/model/desktop/desktop_host.dart";
import "package:entoli_core/model/model_capability.dart"
    show speakerAmong, voiceAmong;
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/voice_style.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";

import "../../app/cephalon/cephalon.dart";
import "../../app/settings/model_roles.dart" show ModelSlot;
import "../../app/settings/scope.dart";
import "../../app/voice/talk_style.dart";
import "../../app/voice/voice_models.dart";
import "../../app/voice/voice_slots.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../voice/read_aloud.dart";
import "../widgets/catalog.dart";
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
    _CephalonPart(),
    _AssistantPart(),
  ];
}

/// Cephalon, voice mode at the desk, where this device's desktop can be
/// driven.
class _CephalonPart extends SettingsSection {
  const _CephalonPart() : super("voice.cephalon", const CephalonSection());

  @override
  bool supported(SettingReader reader) =>
      reader.watch(desktopHostProvider).available;
}

/// Where the system's assistant gesture lands, on a platform that has one.
class _AssistantPart extends SettingsSection {
  const _AssistantPart() : super("voice.assistant", const _AssistantSection());

  @override
  bool supported(SettingReader reader) =>
      reader.watch(assistantLaunchProvider).hasGesture;
}

/// The field picking each of voice mode's models, by the slot it sets, for
/// [style]: a style asks for the slots it talks with, and Cephalon's for
/// those voice mode above does not already.
Map<ModelSlot, List<Widget>> _modelFields(
  BuildContext context,
  WidgetRef ref,
  TalkStyle style,
) {
  final voice = ref.watch(voiceProvider);
  final tr = context.tr.settings;
  final systemHears = ref.watch(systemEngineProvider(style.hearsWith));
  return {
    cephalonModelSlot: [
      _VoiceModelField(
        label: tr.seesTheScreen,
        off: tr.nothingSeesTheScreen,
        slot: cephalonModelSlot,
      ),
    ],
    voiceTalkerSlot: [
      _VoiceModelField(
        label: tr.talksWithYou,
        off: tr.nothingToTalkWithVoice,
        slot: voiceTalkerSlot,
      ),
    ],
    voiceRecognitionSlot: [
      // Where neither a download nor a provider can listen, the system's
      // engine is the only answer, and a picker of one says nothing.
      if (voice.hasModelCatalog)
        _VoiceModelField(
          label: tr.recognitionModel,
          off: tr.nothingToListenWithVoice,
          slot: voiceRecognitionSlot,
        )
      else if (systemHears)
        const _LanguageField(),
    ],
    voiceSpeechSlot: [
      _VoiceModelField(
        label: tr.speechModel,
        off: tr.nothingToSpeakWithReplies,
        slot: voiceSpeechSlot,
        voices: [const _SpeakerField(), _VoiceField(readingVoiceProvider)],
        // One language is heard and spoken, so it is asked once.
        asksLanguage: !systemHears,
      ),
    ],
    voiceLiveSlot: [
      _VoiceModelField(
        label: tr.hearsAndAnswersYou,
        off: tr.nothingToTalkWithVoice,
        slot: voiceLiveSlot,
        voices: [_VoiceField(answeringVoiceProvider)],
      ),
    ],
  };
}

class _VoiceSection extends ConsumerWidget {
  const _VoiceSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voice = ref.watch(voiceProvider);
    final settings = ref.watch(appSettingsProvider);
    final tr = context.tr.settings;
    final style = TalkStyle.of(settings.voiceStyle);
    final fields = _modelFields(context, ref, style);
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
        for (final slot in style.slots) ...fields[slot]!,
        // For a room where listening the whole time does not work.
        ScopedSwitch(
          setting: SettingKeys.voiceTouchToSpeak,
          at: _app,
          title: tr.touchToSpeak,
          subtitle: tr.voiceModeStartsMuted,
        ),
        // A style that answers in a voice of its own leaves the speech model to
        // reading messages out.
        if (!style.slots.contains(voiceSpeechSlot)) ...[
          SectionHeader(tr.readAloud, description: tr.whatReadsAMessageOut),
          ...fields[voiceSpeechSlot]!,
        ],
        if (voice.hasEngineInstalls) const _MissingEngines(),
      ],
    );
  }
}

/// Cephalon's own: which driver sees the screen, the models it needs that
/// voice mode above does not pick already, the permissions it drives with,
/// and the shortcut that starts it.
class CephalonSection extends ConsumerWidget {
  const CephalonSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final tr = context.tr.settings;
    final style = ref.watch(cephalonProvider.notifier).style;
    final voiceSlots = TalkStyle.of(settings.voiceStyle).slots;
    final fields = _modelFields(context, ref, style);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(tr.cephalon, description: tr.cephalonDrivesYourDesktop),
        ScopedRadios(
          setting: SettingKeys.cephalonDriver,
          at: _app,
          title: tr.howItSeesTheScreen,
          options: {
            DeskDriver.screenshots: (
              name: tr.screenshots,
              about: tr.aChatModelIsShown,
            ),
            DeskDriver.live: (name: tr.liveVideo, about: tr.aRealtimeModel),
          },
        ),
        for (final slot in style.slots)
          if (!voiceSlots.contains(slot)) ...fields[slot]!,
        const _DesktopPermissions(),
        PromptedRow(
          label: tr.shortcut,
          shown: settings.cephalonShortcut,
          subtitle: tr.startsAndEndsCephalon,
          initial: settings.cephalonShortcut,
          hint: "ctrl+alt+space",
          onSaved: (chord) => guarded(
            context,
            () => scopeOf(
              ref,
              _app,
            ).write(SettingKeys.cephalonShortcut, chord.trim().toLowerCase()),
          ),
        ),
      ],
    );
  }
}

/// Screen Recording and Accessibility, each granted or a button that asks.
/// A grant is seen once the app is restarted, which macOS asks for.
class _DesktopPermissions extends ConsumerStatefulWidget {
  const _DesktopPermissions();

  @override
  ConsumerState<_DesktopPermissions> createState() =>
      _DesktopPermissionsState();
}

class _DesktopPermissionsState extends ConsumerState<_DesktopPermissions> {
  late var _granted = ref.read(desktopHostProvider).permissions();

  @override
  Widget build(BuildContext context) {
    final tr = context.tr.settings;
    return FutureBuilder(
      future: _granted,
      builder: (context, snapshot) {
        final granted = snapshot.data;
        Widget row(DesktopPermission permission, String title) => ListTile(
          title: Text(title),
          trailing: granted?.has(permission) ?? false
              ? Text(tr.granted)
              : OutlinedButton(
                  onPressed: () async {
                    final host = ref.read(desktopHostProvider);
                    await host.request(permission);
                    if (mounted) {
                      setState(() => _granted = host.permissions());
                    }
                  },
                  child: Text(tr.grant),
                ),
        );
        return Column(
          children: [
            row(DesktopPermission.screen, tr.screenRecording),
            row(DesktopPermission.input, tr.accessibility),
          ],
        );
      },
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
    final reset = scope.resetOf(
      setting,
      title: context.tr.chat.voice,
      write: (name) => guarded(context, () => write(name)),
    );
    if (voices.isEmpty) {
      return PromptedRow(
        label: context.tr.chat.voice,
        shown: name ?? context.tr.settings.noneSent,
        subtitle: context.tr.settings.theProvidersOwnNameFor,
        initial: name ?? "",
        hint: context.tr.settings.asTheProviderNamesIt,
        allowBlank: true,
        reset: reset,
        onSaved: (text) => write(text.trim().isEmpty ? null : text.trim()),
        trailing: preview,
      );
    }
    return ResettableDropdown<String>(
      label: context.tr.chat.voice,
      value: voiceAmong(voices, name),
      offersUnset: false,
      standard: voices.first,
      options: {for (final voice in voices) voice: _titled(voice)},
      onChanged: (picked) => guarded(context, () => write(picked)),
      reset: reset,
      trailing: preview,
    );
  }

  /// A provider's lower-case id for a voice, as a name.
  static String _titled(String voice) =>
      voice.isEmpty ? voice : voice[0].toUpperCase() + voice.substring(1);
}

/// The model in one of voice mode's [slot]s, and beneath it what that model is
/// set up with: which of its voices, and the language where it is the system's.
class _VoiceModelField extends ConsumerWidget {
  const _VoiceModelField({
    required this.slot,
    required this.label,
    required this.off,
    this.voices = const [],
    this.asksLanguage = true,
  });

  final ModelSlot slot;
  final String label;
  final String off;

  /// The fields picking its voice, each drawn only for a model it is about.
  final List<Widget> voices;

  /// False where another field on the page already asks for it.
  final bool asksLanguage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.read(appSettingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ScopedModel(
          keys: slot.keys,
          at: _app,
          title: label,
          offLabel: context.tr.common.none,
          description: off,
          write: (choice) => settings.setVoiceModel(slot, choice),
        ),
        ...voices,
        if (asksLanguage && ref.watch(systemEngineProvider(slot)))
          const _LanguageField(),
      ],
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
    final value = speakerAmong(
      speakers,
      scope.resolve(SettingKeys.voiceSpeaker)!,
    );
    String named(int speaker) => context.tr.settings.voiceN(n: speaker + 1);
    void write(int? speaker) =>
        guarded(context, () => scope.write(SettingKeys.voiceSpeaker, speaker));
    return ResettableDropdown<int>(
      label: context.tr.chat.voice,
      value: value,
      offersUnset: false,
      standard: 0,
      options: {for (var i = 0; i < speakers; i++) i: named(i)},
      onChanged: write,
      reset: scope.resetOf(
        SettingKeys.voiceSpeaker,
        title: context.tr.chat.voice,
        write: write,
        describe: named,
      ),
      trailing: _PreviewButton(
        id: SettingKeys.voiceSpeaker.key,
        sample: ref.watch(resolvedSettingsProvider.select(readingPick)),
      ),
    );
  }
}

/// Which language the device's own engines are asked to hear and speak in.
/// Nothing is drawn where the device names no languages.
class _LanguageField extends ConsumerWidget {
  const _LanguageField();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
