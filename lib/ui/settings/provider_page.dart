import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/widgets/unfold.dart";

import "../../app/settings/provider_edit.dart";
import "../../data/builtin/llm/providers/presets.dart";
import "../../providers.dart";
import "../widgets/environment_section.dart";
import "cli_sign_in_dialog.dart" show CliAccountSection;

/// What Save does with the entry: the providers editor stores it and stays
/// on it, the tour's connect stores it and closes.
typedef SaveProvider = Future<void> Function(ProviderDraft draft);

/// One endpoint the agent can call, as a page drawn for what its class
/// needs: a hosted preset's key in plain words, a local server's nothing to
/// type, a program's sign-in, or every field of one typed in by hand. The
/// name, Save and the key check are every page's.
///
/// A typed key is put to the provider on Save; one it refuses is said on
/// the key, and Save turns into Save anyway.
abstract class ProviderPage extends ConsumerWidget {
  const ProviderPage(
    this.edit, {
    super.key,
    required this.onSave,
    this.leading = PageLeading.back,
    this.onBack,
  });

  /// The page for what [edit] started from, never what it holds now: an
  /// entry typed in by hand stays its page when its API is switched to a
  /// program, and swaps its fields instead.
  factory ProviderPage.of(
    ProviderEdit edit, {
    Key? key,
    required SaveProvider onSave,
    PageLeading leading = PageLeading.back,
    VoidCallback? onBack,
  }) {
    // A saved program has no preset: its entry is its program.
    final program = edit.provider?.api.isCli ?? false;
    final page = switch (edit.preset) {
      CliProvider() => CliProviderPage.new,
      null when program => CliProviderPage.new,
      LocalServerProvider() => LocalServerPage.new,
      _? => KeyedProviderPage.new,
      null => CustomProviderPage.new,
    };
    return page(
      edit,
      key: key,
      onSave: onSave,
      leading: leading,
      onBack: onBack,
    );
  }

  final ProviderEdit edit;
  final SaveProvider onSave;
  final PageLeading leading;
  final VoidCallback? onBack;

  /// What this kind of provider is configured with, under its name.
  List<Widget> fields(BuildContext context, WidgetRef ref);

  /// Whether the name field takes the caret, where nothing below is what a
  /// new entry is mostly about.
  bool get nameFocused => false;

  Future<void> _save(WidgetRef ref) async {
    if (await edit.mayStore(ref.read(keyCheckProvider))) {
      await onSave(edit.draft);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListenableBuilder(
    listenable: edit,
    builder: (context, _) => Scaffold(
      appBar: PageBar(
        title: edit.title,
        leading: leading,
        onBack: onBack,
        actions: [
          PageAction.text(
            label: edit.rejected ? "Save anyway" : "Save",
            prominent: true,
            onPressed: edit.edited && edit.canSave && !edit.checking
                ? () => guarded(context, () => _save(ref))
                : null,
          ),
        ],
      ),
      body: Column(
        children: [
          BusyBar.showing(edit.checking),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _Field(
                  label: "Name",
                  value: edit.name,
                  hint: edit.derivedName,
                  helper: "What the model list calls it",
                  error: edit.nameError,
                  autofocus: nameFocused,
                  onChanged: (text) => edit.change(() => edit.name = text),
                ),
                const SizedBox(height: 16),
                ...fields(context, ref),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// A hosted preset, for someone who does not know what a base URL is: the
/// key, where to get one, and where the provider says what it does with the
/// prompts. The technical fields are folded under Advanced.
class KeyedProviderPage extends ProviderPage {
  const KeyedProviderPage(
    super.edit, {
    super.key,
    required super.onSave,
    super.leading,
    super.onBack,
  });

  PresetTerms get _terms => edit.preset!.terms!;

  /// Whether the key is above Advanced, under its plain name.
  bool get keyAhead => true;

  String intro(String service) =>
      "Entoli needs an access key from your $service account to talk to it. "
      "Create one on $service's website, copy it, and paste it below.";

  void _open(BuildContext context, WidgetRef ref, String url) =>
      ref.read(linkOpenerProvider).open(context, Uri.parse(url));

  @override
  List<Widget> fields(BuildContext context, WidgetRef ref) {
    final service = edit.service;
    return [
      Text(intro(service), style: Theme.of(context).textTheme.bodyMedium),
      if (_terms.keyUrl case final url?) ...[
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.tonalIcon(
            icon: const Icon(Icons.open_in_new, size: 18),
            label: Text("Get a key from $service"),
            onPressed: () => _open(context, ref, url),
          ),
        ),
      ],
      if (keyAhead) ...[
        const SizedBox(height: 16),
        _KeyField(
          edit,
          label: "Access key",
          helper: edit.storedKey != null
              ? "Leave empty to keep the key you saved"
              : "Kept private on this device",
          autofocus: true,
        ),
      ],
      if (_terms.policy case final policy?)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => _open(context, ref, policy),
            child: Text("$service's privacy policy"),
          ),
        ),
      _Advanced(child: _HttpFields(edit, withKey: !keyAhead)),
    ];
  }
}

/// A server on this computer: nothing to type, so nothing but where it
/// runs. It can sit behind a key, which is offered under Advanced.
class LocalServerPage extends KeyedProviderPage {
  const LocalServerPage(
    super.edit, {
    super.key,
    required super.onSave,
    super.leading,
    super.onBack,
  });

  @override
  bool get keyAhead => false;

  @override
  String intro(String service) =>
      "$service runs on this computer, so there is nothing to type. Start "
      "$service before you chat.";
}

/// A program run here: which program, its sign-in, and what it runs with.
/// No key: it holds its own sign-in.
class CliProviderPage extends ProviderPage {
  const CliProviderPage(
    super.edit, {
    super.key,
    required super.onSave,
    super.leading,
    super.onBack,
  });

  @override
  List<Widget> fields(BuildContext context, WidgetRef ref) => [
    _CliFields(edit),
  ];
}

/// An endpoint typed in by hand: its API, and every field that API takes,
/// swapped when the API is.
class CustomProviderPage extends ProviderPage {
  const CustomProviderPage(
    super.edit, {
    super.key,
    required super.onSave,
    super.leading,
    super.onBack,
  });

  @override
  bool get nameFocused => edit.adding;

  @override
  List<Widget> fields(BuildContext context, WidgetRef ref) => [
    DropdownButtonFormField<LlmApi>(
      initialValue: edit.api,
      isExpanded: true,
      decoration: const InputDecoration(labelText: "API"),
      items: [
        const DropdownMenuItem(
          value: LlmApi.openai,
          child: Text("OpenAI-compatible"),
        ),
        const DropdownMenuItem(
          value: LlmApi.anthropic,
          child: Text("Anthropic"),
        ),
        // A program run here, a desktop's own or in Android's Linux, which
        // iOS cannot do; an entry synced onto it still shows what it is.
        for (final cli in cliProviderPresets)
          if (cli.supported || edit.api == cli.config.api)
            DropdownMenuItem(
              value: cli.config.api,
              child: Text(cli.config.displayName),
            ),
      ],
      onChanged: (value) =>
          edit.change(() => edit.api = value ?? LlmApi.openai),
    ),
    const SizedBox(height: 16),
    edit.api.isCli ? _CliFields(edit) : _HttpFields(edit, withKey: true),
  ];
}

/// A text field over one of the edit's values. It owns its controller and
/// follows [value] where it changes from outside the field: a file chosen,
/// a key removed.
class _Field extends StatefulWidget {
  const _Field({
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint,
    this.helper,
    this.error,
    this.autofocus = false,
    this.obscure = false,
    this.suffix,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final String? hint;
  final String? helper;
  final String? error;
  final bool autofocus;
  final bool obscure;
  final Widget? suffix;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  late final _text = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(_Field old) {
    super.didUpdateWidget(old);
    if (widget.value != _text.text) _text.text = widget.value;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    autofocus: widget.autofocus,
    obscureText: widget.obscure,
    onChanged: widget.onChanged,
    decoration: InputDecoration(
      labelText: widget.label,
      hintText: widget.hint,
      helperText: widget.helper,
      helperMaxLines: 3,
      errorText: widget.error,
      errorMaxLines: 2,
      suffixIcon: widget.suffix,
    ),
  );
}

/// The key, said refused where the provider refused it, and the way to
/// clear one stored.
class _KeyField extends StatelessWidget {
  const _KeyField(
    this.edit, {
    required this.label,
    required this.helper,
    this.autofocus = false,
  });

  final ProviderEdit edit;
  final String label;
  final String helper;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _Field(
        label: label,
        value: edit.key,
        helper: helper,
        obscure: true,
        autofocus: autofocus,
        error: edit.rejected ? keyRefused(edit.draft.config) : null,
        onChanged: (text) => edit.change(() => edit.key = text),
      ),
      if (edit.storedKey != null && !edit.removeKey)
        TextButton(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: () => edit.change(() {
            edit.key = "";
            edit.removeKey = true;
          }),
          child: const Text("Remove saved key"),
        ),
    ],
  );
}

/// [child] folded under an Advanced toggle.
class _Advanced extends StatefulWidget {
  const _Advanced({required this.child});

  final Widget child;

  @override
  State<_Advanced> createState() => _AdvancedState();
}

class _AdvancedState extends State<_Advanced> {
  var _open = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextButton.icon(
        style: TextButton.styleFrom(padding: EdgeInsets.zero),
        icon: UnfoldTurn(
          open: _open,
          turns: 0.5,
          child: const Icon(Icons.expand_more),
        ),
        label: const Text("Advanced"),
        onPressed: () => setState(() => _open = !_open),
      ),
      Unfold(
        open: _open,
        builder: (_) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: widget.child,
        ),
      ),
    ],
  );
}

/// What an endpoint reached over HTTP is configured with, in the terms the
/// endpoint itself uses. [withKey] where no field above already asks for
/// the key; otherwise the variable an empty key falls back to is said.
class _HttpFields extends ConsumerWidget {
  const _HttpFields(this.edit, {required this.withKey});

  final ProviderEdit edit;
  final bool withKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stored = edit.storedKey != null;
    final env = (edit.provider ?? edit.preset?.config)?.apiKeyEnv;
    final store = ref.read(appSecretsProvider).encrypted
        ? "OS keyring"
        : "app secret store";
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Field(
          label: "Base URL",
          value: edit.baseUrl,
          hint: edit.preset?.config.baseUrl,
          helper: "The versioned root, e.g. https://api.openai.com/v1",
          onChanged: (text) => edit.change(() => edit.baseUrl = text),
        ),
        const SizedBox(height: 16),
        if (withKey) ...[
          _KeyField(
            edit,
            label: "API key",
            helper: stored
                ? "Leave empty to keep the stored key"
                : env == null
                ? "Stored in the $store"
                : "Leave empty to read \$$env from the environment",
          ),
          const SizedBox(height: 16),
        ] else if (env != null && !stored) ...[
          Text(
            "With the access key left empty, \$$env is read from the "
            "environment.",
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
        ],
        _Field(
          label: "Models endpoint",
          value: edit.modelsEndpoint,
          helper:
              "Empty lists the models models.dev has for it. Filled, lists "
              "this endpoint's instead, e.g. "
              "http://localhost:11434/v1/models.",
          onChanged: (text) => edit.change(() => edit.modelsEndpoint = text),
        ),
        const SizedBox(height: 16),
        _Field(
          label: "Provider ID",
          value: edit.catalogId,
          hint: edit.preset?.config.catalogId,
          helper:
              "Its id on models.dev, which lists its models when the models "
              "endpoint is empty, e.g. google. Empty matches it by base URL.",
          onChanged: (text) => edit.change(() => edit.catalogId = text),
        ),
      ],
    );
  }
}

/// What a program run here is configured with.
class _CliFields extends ConsumerWidget {
  const _CliFields(this.edit);

  final ProviderEdit edit;

  Future<void> _choose(WidgetRef ref) async {
    final file = await ref
        .read(filePickerProvider)
        .file(confirmLabel: "Use this program");
    if (file != null) edit.change(() => edit.command = file.path);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cli = cliPresetOf(edit.api);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(cli.about, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 16),
        // Keyed by the program, so switching the API asks the other one.
        // Signed in under the id the entry is saved with.
        CliAccountSection(key: ValueKey(edit.api), config: edit.draft.config),
        const SizedBox(height: 16),
        _Field(
          label: "Executable",
          value: edit.command,
          hint: cli.defaultCommand,
          helper: "Empty runs ${cli.defaultCommand} from PATH",
          onChanged: (text) => edit.change(() => edit.command = text),
          suffix: IconButton(
            tooltip: "Choose a file",
            icon: const Icon(Icons.folder_open),
            onPressed: () => guarded(context, () => _choose(ref)),
          ),
        ),
        const SizedBox(height: 16),
        EnvironmentSection(
          env: edit.env,
          description: "What the program runs with, over the app's own.",
          onSaved: (next) async => edit.change(() => edit.env = next),
        ),
      ],
    );
  }
}
