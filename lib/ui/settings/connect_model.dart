import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/l10n/phrases.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/desk.dart";

import "../../app/first_run.dart";
import "../../app/settings/cli_account.dart" show connectCli;
import "../../core/l10n/phrases.dart";
import "../../data/builtin/llm/providers/presets.dart";
import "../../providers.dart";
import "advanced_row.dart" show AdvancedShown;
import "cli_sign_in_dialog.dart" show showCliSignIn;
import "llm_settings.dart" show newChatModelField, titleModelField;
import "providers_editor.dart" show connectProvider;
import "settings_category.dart";
import "slide.dart";

/// The tour's [ModelSlide] on its own, for a launch past the tour that has
/// no provider set: left only by Done, once a model answers.
class ConnectModelPage extends ConsumerWidget {
  const ConnectModelPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => PopScope(
    canPop: false,
    child: DeskScaffold(
      body: const ModelSlide(),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              FilledButton(
                onPressed: ref.watch(modelReadyProvider)
                    ? () => _done(context, ref)
                    : null,
                child: Text(context.tr(CommonPhrase.done)),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// Popped to the first route rather than by one, so a second tap while the
  /// write lands does not take the app's own route too.
  static Future<void> _done(BuildContext context, WidgetRef ref) {
    final navigator = Navigator.of(context);
    return guarded(context, () async {
      await ref.read(appSettingsProvider.notifier).setProviderSet();
      navigator.popUntil((route) => route.isFirst);
    });
  }
}

/// Where the model runs: a service by the name its user knows it by,
/// connected with its recommended models, or the settings that hold the
/// rest. A service chosen here answers new chats at its own defaults, so
/// nothing is picked, unless models are reachable with nothing answering:
/// a setup from before, the one case that gets the pickers.
class ModelSlide extends ConsumerWidget {
  const ModelSlide({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = agentModels(ref.watch(availableModelsProvider).value);
    final unanswered = ref.watch(
      appSettingsProvider.select((s) => s.defaultProviderId == null),
    );
    return Slide(
      title: context.tr(DevicesPhrase.connectAModel),
      standfirst: count == 0
          ? context.tr(DevicesPhrase.setOneUpToContinue)
          : context.tr.count(
              count,
              DevicesPhrase.nModelReady,
              DevicesPhrase.nModelsReady,
            ),
      // Green only once nothing is left to pick before Next.
      done: count > 0 && !unanswered,
      children: [
        _SetupRows([
          for (final service in welcomeProviders)
            if (service.supported)
              _SetupRow(
                icon: Icons.cloud_outlined,
                title: service.serviceName,
                detail: context.tr(service.connectHint),
                open: (context) => _connect(context, ref, service),
              ),
          _SetupRow.category(
            title: context.tr(DevicesPhrase.localModel),
            detail: context.tr(DevicesPhrase.downloadAModelNoKey),
            category: SettingsCategory.onDevice,
          ),
          _SetupRow.category(
            title: context.tr(ModelsPhrase.advanced),
            detail: context.tr(DevicesPhrase.otherProvidersAndEndpointsBy),
            category: SettingsCategory.providers,
          ),
        ]),
        if (count > 0 && unanswered) ...[
          const SizedBox(height: 16),
          newChatModelField(context.tr),
          AdvancedShown(child: titleModelField(context.tr)),
        ],
      ],
    );
  }

  /// [service], connected as its kind is: a program installed and signed
  /// in, an API through its preset's dialog. Either answers new chats.
  static Future<void> _connect(
    BuildContext context,
    WidgetRef ref,
    OfferedByName service,
  ) => guarded(
    context,
    () => switch (service) {
      final CliProvider cli => connectCli(
        ref.read,
        cli,
        signIn: (config) => showCliSignIn(context, config),
      ),
      _ => connectProvider(context, service),
    },
  );
}

/// How far a row's ink reaches past its words.
const _rowInset = 8.0;

/// A way into something set up elsewhere: a settings category on its own,
/// or a provider's dialog.
class _SetupRow extends StatelessWidget {
  const _SetupRow({
    required this.icon,
    required this.title,
    required this.detail,
    required this.open,
  }) : category = null;

  const _SetupRow.category({
    required this.title,
    required this.detail,
    required SettingsCategory this.category,
  }) : icon = null,
       open = null;

  final IconData? icon;
  final String title;
  final String detail;
  final Future<void> Function(BuildContext context)? open;
  final SettingsCategory? category;

  @override
  Widget build(BuildContext context) {
    final category = this.category;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: _rowInset),
      leading: Icon(icon ?? category!.icon, color: muted),
      title: Text(title),
      subtitle: Text(detail),
      trailing: Icon(Icons.chevron_right, color: muted),
      onTap: () => category == null
          ? open!(context)
          : openSettings(context, category: category, focus: true),
    );
  }
}

/// [rows] on the sheet, parted by hairlines, less those whose category is
/// not offered here.
class _SetupRows extends ConsumerWidget {
  const _SetupRows(this.rows);

  final List<_SetupRow> rows;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: ruled([
      for (final row in rows)
        if (row.category?.offered(ref) ?? true) row,
    ], indent: _rowInset + 40),
  );
}
