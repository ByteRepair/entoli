# The packages

## The adapters

`packages/entoli_<capability>/` is one platform capability: the core's
interfaces implemented with the Flutter plugins it takes, and nothing else.
Adapters: voice, files, links, share, scanner, webview, sync_transport, shell,
paths, menu, browser, integrations, cloud. An adapter depends on the core and
its plugins, never a front end, and on another adapter only where it builds on
it. It may carry a self-registering plugin no Dart imports:
`cryptography_flutter` in `entoli_sync_transport` puts the platform's ciphers
under `cryptography`. Each has notes in its `lib/AGENTS.md`.

## The two front ends

A front end is the composition: it depends on the core and the adapters it
chose and binds every interface at its root.

- **The app** (`packages/entoli_app/`) binds them in `AppSession`
  (`app_root.dart`), `providers.dart` declaring its own ports and
  `core/platform/` building each platform's implementations. It also has
  `ui/` (pages and widgets), `app/` (controllers), and `data/` (what only the
  app runs: sync, secrets, triggers, on-device models, CLI providers). It takes
  every adapter.
- **The viewer** (`packages/entoli_share_viewer/`) is the core, read-only, in
  a browser. It takes only `entoli_links` and implements the rest it needs;
  see its `AGENTS.md`.

Two tests hold this: `test/core/plugin_boundary_test.dart` walks the pubspecs
(the core reaches no plugin; a front end only through an adapter it chose) and
`test/core/bindings_test.dart` checks every unbound core port (a provider
throwing `UnimplementedError`) is bound in each front end's composition and
the test harness, and every app port in `AppSession`. Both, and the import
graph test, are the root's `test/` since they read the whole workspace.
