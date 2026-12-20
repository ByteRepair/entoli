#!/usr/bin/env bash
# Packages and codegen: everything a checkout needs before anything compiles.
set -euo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/.."

# Enforced on CI: pubspec.lock is committed, and a lock that disagrees with
# pubspec.yaml should fail a build rather than resolve something new. Locally
# it is left free to update, which is how a dependency change lands in it.
flutter pub get ${CI:+--enforce-lockfile}
# The interface's words, from each package's l10n/<language>.csv.
for config in packages/*/slang.yaml; do
  (cd "$(dirname "$config")" && dart run slang)
done
# Build_runner before the generators: they import the domain (gen_bundled_skills
# reaches models.dart through skill_validate), whose freezed and json parts do
# not exist until this has run — a cold checkout cannot compile them first.
(cd packages/entoli_core && dart run build_runner build)
# The menu bar's protocol, both ends.
(cd packages/entoli_menu && dart run pigeon --input pigeons/menu.dart)
# CloudKit's contract, both ends.
(cd packages/entoli_cloud && dart run pigeon --input pigeons/cloud.dart)
# The phones' sign-in browser, both ends.
(cd packages/entoli_links && dart run pigeon --input pigeons/sign_in_browser.dart)
# Each platform's integration contract, both ends.
(cd packages/entoli_integrations && for contract in pigeons/*.dart; do
  dart run pigeon --input "$contract"
done)
# Cephalon's native contract, every desktop's end.
(cd packages/entoli_cephalon && dart run pigeon --input pigeons/cephalon.dart)
dart run tool/gen_bundled_skills.dart
dart run tool/gen_prompts.dart
dart run tool/gen_privacy_policy.dart
dart run tool/gen_licence.dart

# `version.json` is a declared asset; About reads it on platforms whose
# build tool does not write its own.
version="$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)"
printf '{"version":"%s"}\n' "$version" > assets/version.json
