# The workspace tests

These tests read the whole workspace, so they live at the root rather than in a
package (see "Development" in the root `AGENTS.md`).

Two hold the package layering: `plugin_boundary_test.dart` walks the pubspecs
— the core reaches no plugin, and a front end reaches one only through an
adapter it chose — and `bindings_test.dart` checks that every port the core
declares unbound (a provider throwing `UnimplementedError`) is bound in each
front end's composition and in the test harness, and every port of the app's in
`AppSession`. `import_graph_test.dart` holds the import direction.
