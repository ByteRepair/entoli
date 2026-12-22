import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/provider_usage.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";

import "../../app/provider_usage_words.dart";
import "../../core/l10n/translation.dart";
import "../../data/builtin/llm/providers/presets.dart";
import "../../providers.dart";
import "../widgets/add_button_row.dart";
import "../widgets/editable_row.dart";
import "../widgets/section_header.dart";
import "providers_editor.dart";
import "provider_picker.dart";
import "settings_category.dart";
import "settings_part_page.dart";

class ProviderSettings extends SettingsCategoryPage {
  const ProviderSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.providers;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("providers.list", ProvidersSection()),
  ];
}

class ProvidersSection extends ConsumerWidget {
  const ProvidersSection({super.key});

  Future<void> _add(BuildContext context) =>
      showProviderPicker(context, connect: addProvider);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final providers = ref.watch(appSettingsProvider).llmProviders;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (providers.isEmpty) const _RecommendedProvider(),
        SectionHeader(
          context.tr.settings.providers,
          description: providers.isEmpty
              ? context.tr.models.noneYetTheAgentCannot
              : context.tr.models.whereTheModelsComeFrom,
        ),
        for (final provider in providers)
          EditableRow(
            title: provider.displayName,
            subtitle: providerStatusOf(ref, provider, context.tr),
            removeLabel: context.tr.settings.removeName(
              name: provider.displayName,
            ),
            onTap: () =>
                guarded(context, () => editProviders(context, provider)),
            onRemove: () =>
                guarded(context, () => removeProvider(context, provider)),
            detail: ProviderUsageView(provider.id),
          ),
        AddButtonRow(
          child: OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: Text(context.tr.models.addProvider),
            onPressed: () => guarded(context, () => _add(context)),
          ),
        ),
      ],
    );
  }
}

class _RecommendedProvider extends ConsumerStatefulWidget {
  const _RecommendedProvider();

  @override
  ConsumerState<_RecommendedProvider> createState() =>
      _RecommendedProviderState();
}

class _RecommendedProviderState extends ConsumerState<_RecommendedProvider> {
  static final _signUp = Uri.parse("https://signin.ollama.com/sign-up");

  static const _ollamaCloud = OllamaCloudProvider();
  static final _privacy = Uri.parse(_ollamaCloud.terms!.policy!);

  final _apiKey = TextEditingController();

  @override
  void dispose() {
    _apiKey.dispose();
    super.dispose();
  }

  Future<void> _addWithKey() async {
    final key = _apiKey.text.trim();
    if (key.isEmpty) return;
    // Notifier first: adding the provider unmounts this card on the next
    // frame, and the save must outlive it.
    final notifier = ref.read(appSettingsProvider.notifier);
    await notifier.upsertProvider(_ollamaCloud.config, setKey: key);
  }

  @override
  Widget build(BuildContext context) {
    final hasKey = _apiKey.text.trim().isNotEmpty;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr.models.entoliWorksWithBothPrivacy),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () =>
                  ref.read(linkOpenerProvider).open(context, _signUp),
              child: Text(context.tr.models.signUp),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () =>
                  ref.read(linkOpenerProvider).open(context, _privacy),
              child: Text(context.tr.models.ollamaCloudPrivacyPolicy),
            ),
            const Divider(height: 32),
            Text(context.tr.models.alreadyHaveAKey),
            const SizedBox(height: 8),
            TextField(
              controller: _apiKey,
              obscureText: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => guarded(context, _addWithKey),
              decoration: InputDecoration(
                labelText: context.tr.models.ollamaApiKey,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: hasKey ? () => guarded(context, _addWithKey) : null,
              child: Text(context.tr.models.addOllamaCloud),
            ),
          ],
        ),
      ),
    );
  }
}

/// A configured provider's allowances, one bar each; nothing while it is
/// asked or where the provider says nothing.
class ProviderUsageView extends ConsumerWidget {
  const ProviderUsageView(this.providerId, {super.key});

  final String providerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usages =
        ref.watch(providerUsageProvider(providerId)).value ?? const [];
    if (usages.isEmpty) return const SizedBox.shrink();
    final now = ref.read(clockProvider).now();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final usage in usages)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(describeUsage(usage, now, context.tr)),
                  // A balance has nothing to measure it against, so no bar.
                  if (usage is UsageWindow) ...[
                    const SizedBox(height: 2),
                    LinearProgressIndicator(
                      value: usage.fraction,
                      semanticsLabel: usage.label.said(context.tr),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
