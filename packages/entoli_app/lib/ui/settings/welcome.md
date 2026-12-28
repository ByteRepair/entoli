# The welcome tour and first run

**Welcome** is the tour rather than a list of sections:
`WelcomePage`, a `PageView` walked by swipe or by Back and Next under its dots,
each page fading as it leaves, which the category's button opens. It is a
`DeskScaffold`: the slides are read, so they lie on the sheet, and the dots and
buttons that walk them on the desk; the model page's ways in are rows parted by
hairlines, not a card each. It is the first-run screen too: `openFirstRun`,
asked as the app starts, opens it over the app while `licenceAccepted` in
`settings.json` is still false, and on a first launch it cannot be left but by
its Done. Done also writes `providerSet`: past the tour, a
launch where that is false — iOS's migration to an arm64 Linux, which deletes
every CLI provider — opens `ConnectModelPage`, the tour's `ModelSlide`
(`connect_model.dart`) on its own with the same gate, whose Done sets it. It is
set on leaving rather than on opening, so an app killed there asks again. Ahead
of it, on any launch, `SetupPage`
(`packages/entoli_app/lib/ui/initial_setup_gate.dart`) runs over the device's
`SetupPlan` while a step of it is not done, its sequencing the `FirstRunSetup`
notifier (`firstRunSetupProvider`, `packages/entoli_app/lib/app/first_run.dart`)
and the page only what it draws. A plan is what a platform hands the one setup
screen: its `SetupStep`s in order and a `SetupProgress` — the bar's policy.
`setupPlanProvider` builds it from the app's `SetupSource`s
(`EntoliApp.setupSources`, `builtInSetupSources` by default), each adding the
steps it needs on this device, in the order they are listed. Every plan starts
with `ModelCatalogSetup`, models.dev's catalog, which the pickers, the limits
and the prices all read; it is the one step that `repeats` on every device, so a
later launch whose `models.json` has gone opens the page for it alone and then
carries on into the app, the tour being only for a launch before
`licenceAccepted`. Then, where a Linux can run (proot on Android, the emulator
on iOS) Alpine as the terminal, so a phone user never has to find the Terminal
page — run again later only where the pick is a Linux this device no longer runs
(iOS's x86 Alpine) — its bar the download alone (`StepProgress`); where the
agent's browser is one the app launches — the desktops — Helium as that browser,
which makes the embedded browser the desktops' default where it used to be off,
its bar the whole plan (`PlanProgress`, each step an equal share and unpacking
its `unpackShare` of that, so it only moves forward). The page runs the steps
one after another, each started when the one before is done or skipped; a step
is done when its setting is picked, so the page has no Next. A failure offers
Retry, or a Skip that lasts the launch; a step with no `whenSkipped` offers
Retry alone, and the page is not left until it is done. A step subclass says
what it is called, what sits under the title, when it is done, how it is
started, and where it has got; a `DownloadSetupStep` reads the last from the
download catalog it installs through, and its line under the bar is
"Downloading" or "Unpacking" and that name. The tour is three pages, and a page
is added only when what it says cannot ride one already there. The intro says
what the app is as one point at a time under the name — the points step to the
next every few seconds in a slot of their own height, none while motion is off
or the page is covered — and on a desktop the space under it offers the import
cards: one `CheckboxCard` per `ImportSource` from `importSourcesProvider`
(Claude, Codex, T3Code, Antigravity), each with its `ProviderLogoMark`. The
first page's forward button is `Skip` while nothing is ticked and `Next` once
something is, which opens `ImportPage` (`import_page.dart`, the same page
Settings > Data has) for the ticked tools and walks on to the model page when
that page closes, however it was left, so the forward button never dead-ends on
the review; the phones show no cards and keep `Next`. The model page holds Next
until some model is reachable and a default is picked, and picks nothing itself:
its rows are the services a plan someone pays for answers through
(`welcomeProviders`), grouped by how they are reached — sign-in, API key, or
the local rows, On This Device and More Options — each service carrying its
`ProviderLogoMark` and a tick where a provider answering it is already
configured. A service is connected as its kind is — a CLI by
`connectCli`, installed if Entoli has no copy of it, which is the one place a
program is installed (no first-run step does it ahead of time), and signed in if
it is not (`showCliSignIn`: a `CliSignInDialog` over a `CliAccount` of its own,
the program's own sign-in run; see "The sign-in dialog") — `connectCli` itself
lives in `app/settings/cli_account.dart` and is handed the sign-in to run, so it
is tested with no dialog — an API on its preset's provider page, alone
(`connectProvider`) — and adopted, answering new chats at its own default, which
the settings on Automatic follow; connecting one already configured adopts that
entry rather than adding a second. A downloaded model answers where no provider
does, so On This Device needs no picking either. The provider page is the way to
sign in outside the tour: a CLI's page shows `CliAccountSection`: whether the
account in the entry's own folder is signed in, Sign in where it is not, and
Sign in again where it is, which signs the program out first so the sign-in is a
new one, perhaps another account. The steps are `CliAccount`, which every place
that signs a program in draws through `CliSignInDialog`, which keeps the app
alive while it is open and closes when the program exits.

**The sign-in dialog** says one thing once the page is up: finish signing in
there. The page opens without a button for it, since the service was just
picked. On a desktop the program opens it itself (`opensSignInPage`) and the
app must not: that is a second tab, and the link Claude CLI prints is a
different page, one that ends in a code. On the phones the app opens it, once it
is on screen, since Android drops what an app opens from behind another. Which
page is `CliSignIn`'s to settle: the one the program asked for, or the link it
only printed once `askGrace` has passed with none asked for. Copying the link
and pasting a code are under "Having trouble?", which unfolds by itself when the
app opens a page that was only printed, or when nothing would open it. Google's sign-in always ends in a code
(`signInNeedsCode`), so its field is in plain sight.

The default and title model pickers are drawn
only where models are reachable and nothing answers new chats — a setup from
before this — which is the one case Next would otherwise wait on with nothing to
press. The optional extras have no page: each is found in its own settings
category. The last page says AI can make mistakes and holds Done behind a
checkbox taking responsibility for what the user lets it do, at the end of the
AGPL text (`bundledLicence`, embedded from `LICENSE` by
`tool/gen_licence.dart`), so reaching it means passing the licence. The tick
frees Done; Done is what stores it, as `licenceAccepted`, the flag both gates
read. It replaced `welcomeSeen`, so an install from before walks the tour once
more. Unticking on a replay confirms, clears it and restarts the app
(`AppRestart`), which stops whatever the session was running and lands on the
tour: a restart rather than a close, since iOS cannot close itself and Apple
rejects apps that try. Done, on the first run or a replay, opens a "Welcome to
Entoli" chat in the default project and leaves settings for it
(`finishWelcomeTour`): its log is seeded with a `/entoli-welcome-party` message,
composed like any `/skill` message so the skill's instructions ride every later
turn without a system record, and the skill's greeting as a finished assistant
turn under it.

**The tutorial follows the tour.** `openFirstRun` calls `openTutorialIfNeeded`
(`packages/entoli_app/lib/ui/tutorial.dart`) after the tour (or the model page
where a migration reopened it) and on any launch where `tutorialFinished` in
`settings.json` is false, so leaving it unfinished asks again on the next
launch. Finished or skipped, the flag is written true; finishing also opens the
welcome party chat the tour made, so the hand-off ends where it began. Replaying
the tour from Settings runs the tutorial regardless of the flag when Done is
pressed, so the tutorial follows a replay too.
Its steps are `tutorialStepsProvider`'s, and the widgets they point at carry
the `TutorialAnchor` ids of `packages/entoli_app/lib/ui/anchor_ids.dart`.
