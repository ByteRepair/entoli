# The live test

`packages/entoli_app/test/live/builtin_live.dart` drives a real provider through
the production path. It deliberately does **not** call
`TestWidgetsFlutterBinding.ensureInitialized()`: that installs an
`HttpOverrides` answering every request with a 400, which is the whole of what a
live test is for. That rules out `rootBundle`, so it copies `assets/prompts/`
off disk instead of using `BundledPrompts`. Not a `_test.dart` file, so
`flutter test` skips it.
