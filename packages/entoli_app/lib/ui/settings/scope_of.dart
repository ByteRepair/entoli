import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/transcript/reader.dart" show WidgetReader;

import "../../app/settings/scope.dart";

/// The settings at [at], rebuilt as its documents change.
SettingsScope scopeOf(WidgetRef ref, ScopeAddress at) =>
    scopeAt(WidgetReader(ref), at);
