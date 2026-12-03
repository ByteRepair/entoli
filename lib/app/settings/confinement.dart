import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:entoli_core/model/confinement.dart";
import "package:entoli_core/model/project.dart" show ProjectRef;

import "../../providers.dart";

/// What the picked driver does about the sandbox: the environment's own
/// answer, with nothing installed falling back to the host's.
final pickedConfinementProvider = Provider<Confinement>((ref) {
  final selected = ref.watch(appSettingsProvider.select((s) => s.rootfsId));
  final installed = ref.watch(installedRootfsProvider);
  return selected == null || !installed.contains(selected)
      ? ref.watch(hostConfinementProvider)
      : Confinement.guest;
});

/// Whether the picked driver enforces the sandbox: what the Terminal page's
/// status card says, drawn either way.
final sandboxSupportedProvider = Provider<bool>(
  (ref) => ref.watch(pickedConfinementProvider).enforcesSandbox,
);

/// Whether [project]'s device enforces the sandbox, so its settings offer
/// the sandbox's controls, which elsewhere would change nothing. A paired
/// device says so with the project; one that has not said, a build from
/// before it did, keeps them.
ProviderListenable<bool> sandboxSupportedOn(ProjectRef project) =>
    project.device == null
    ? sandboxSupportedProvider
    : remoteProjectProvider(project).select((p) => p?.sandboxed ?? true);
