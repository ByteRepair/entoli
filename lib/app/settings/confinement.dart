import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/confinement.dart";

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

/// Whether settings on a device (null: this one) offer the sandbox's
/// controls, which elsewhere would change nothing. This device answers by
/// its driver; a paired device's is not known here, so its stay for it to
/// enforce.
final offersSandboxOnProvider = Provider.family<bool, String?>(
  (ref, device) => device != null || ref.watch(sandboxSupportedProvider),
);
