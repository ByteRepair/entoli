import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart" show LlmApi;
import "package:entoli_core/model/provider_logo.dart";
import "package:entoli_core/view/edition.dart" show Edition;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/desk.dart";
import "package:entoli_core/view/widgets/provider_logo.dart";

import "../../app/first_run.dart";
import "../../app/settings/provider_account.dart" show connectAccount;
import "../../core/l10n/translation.dart";
import "../../data/builtin/llm/providers/presets.dart";
import "../../providers.dart";
import "advanced_row.dart" show AdvancedShown;
import "sign_in_dialog.dart" show showSignIn;
import "llm_settings.dart" show newChatModelField, titleModelField;
import "providers_editor.dart" show connectProvider;
import "settings_category.dart";
import "settings_pages.dart" show OfferedCategory;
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
                child: Text(context.tr.common.done),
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
/// connected with its recommended models, or the settings that hold the rest.
/// A service chosen here answers new chats at its own defaults, so the pickers
/// appear only for an older setup, with models reachable and none answering.
class ModelSlide extends ConsumerWidget {
  const ModelSlide({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final count = ref.watch(agentModelCountProvider);
    final unanswered = ref.watch(
      resolvedSettingsProvider.select((s) => s.defaultProviderId == null),
    );
    final providers = ref.watch(
      appSettingsProvider.select((s) => s.llmProviders),
    );
    final connected = {
      for (final config in providers) providerOf(config).runtimeType,
    };
    final cliApis = {for (final config in providers) config.api};
    final signIn = <_SetupRow>[];
    final withKey = <_SetupRow>[];
    for (final service in welcomeProviders) {
      if (!service.supported) continue;
      final row = _SetupRow(
        logo: service.logo,
        title: service.serviceName,
        detail: service.connectHint.said(tr),
        connected: _answers(service, cliApis, connected),
        open: (context) => _connect(context, ref, service),
      );
      (service is AccountProvider ? signIn : withKey).add(row);
    }
    return Slide(
      title: tr.devices.connectAModel,
      standfirst: count == 0
          ? tr.devices.chooseOneYouAlreadyHave
          : tr.devices.nModelsReady(n: count),
      // Green only once nothing is left to pick before Next.
      done: count > 0 && !unanswered,
      children: [
        _SetupRows([
          if (signIn.isNotEmpty)
            _SetupGroup(tr.devices.connectSignInCaption, signIn),
          if (withKey.isNotEmpty)
            _SetupGroup(tr.devices.connectApiKeyCaption, withKey),
          _SetupGroup(tr.devices.connectLocalCaption, [
            _SetupRow.category(
              title: tr.devices.onThisDevice,
              detail: tr.devices.downloadAFreeModelPrivate,
              category: SettingsCategory.onDevice,
            ),
            _SetupRow.category(
              title: tr.devices.moreOptions,
              detail: tr.devices.useAnotherProviderOrYour,
              category: SettingsCategory.providers,
            ),
          ]),
        ]),
        if (count > 0 && unanswered) ...[
          const SizedBox(height: 16),
          newChatModelField(tr),
          AdvancedShown(child: titleModelField(tr)),
        ],
      ],
    );
  }

  /// Whether a configured provider answers [service]: a CLI by its program
  /// (in [apis]), an API service by the class its preset or host resolves to
  /// (in [kinds]).
  static bool _answers(
    OfferedByName service,
    Set<LlmApi> apis,
    Set<Type> kinds,
  ) => service is CliProvider
      ? apis.contains(service.config.api)
      : kinds.contains(service.runtimeType);

  /// [service], connected as its kind is: an account signed in to, an API
  /// through its preset's dialog.
  static Future<void> _connect(
    BuildContext context,
    WidgetRef ref,
    OfferedByName service,
  ) => guarded(
    context,
    () => switch (service) {
      final AccountProvider account => connectAccount(
        ref.read,
        account,
        signIn: (config) => showSignIn(context, config),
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
    required this.logo,
    required this.title,
    required this.detail,
    required this.connected,
    required this.open,
  }) : category = null;

  const _SetupRow.category({
    required this.title,
    required this.detail,
    required SettingsCategory this.category,
  }) : logo = null,
       connected = false,
       open = null;

  /// The service's mark, in place of the category's icon.
  final ProviderLogo? logo;
  final String title;
  final String detail;

  /// Whether a provider answering this service is already configured here.
  final bool connected;
  final Future<void> Function(BuildContext context)? open;
  final SettingsCategory? category;

  @override
  Widget build(BuildContext context) {
    final category = this.category;
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final logo = this.logo;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: _rowInset),
      leading: logo == null
          ? Icon(category!.icon, color: muted)
          : ProviderLogoMark(logo, size: 28),
      title: Text(title),
      subtitle: Text(detail),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (connected) ...[
            Icon(
              Icons.check_circle,
              size: 18,
              color: Edition.of(context).success,
            ),
            const SizedBox(width: 4),
          ],
          Icon(Icons.chevron_right, color: muted),
        ],
      ),
      onTap: () => category == null
          ? open!(context)
          : openSettings(context, category: category, focus: true),
    );
  }
}

/// A caption and the rows under it.
class _SetupGroup {
  const _SetupGroup(this.caption, this.rows);

  final String caption;
  final List<_SetupRow> rows;
}

/// [groups] on the sheet: each caption over its rows, parted by hairlines,
/// less those whose category is not offered here.
class _SetupRows extends ConsumerWidget {
  const _SetupRows(this.groups);

  final List<_SetupGroup> groups;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in groups) ...[
          if ([
                for (final row in group.rows)
                  if (row.category?.offered(ref) ?? true) row,
              ]
              case final rows when rows.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(_rowInset, 12, _rowInset, 4),
              child: Text(
                group.caption,
                style: theme.textTheme.labelMedium?.copyWith(color: muted),
              ),
            ),
            ...ruled(rows, indent: _rowInset + 40),
          ],
        ],
      ],
    );
  }
}
