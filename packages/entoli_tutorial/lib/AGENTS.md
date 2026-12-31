# The tutorial

`entoli_tutorial` is the guided tutorial's floating guide windows. `showTutorial`
puts the guide in the root `Overlay` and returns how the run ended. An entry,
not a route: the navigator keeps a route it does not own above every route the
app pushes after it, and what a step points at — the composer's menu, a dialog
— is one of those. `TutorialGuide` takes the core's `UiHold` while it is up, so
the app's key handler and menus stand down; a follower of the hold is told once
the frame is over, since the guide mounts and unmounts inside the overlay's
build.

`TutorialGuide` draws the current `TutorialStep`: its title, content
(`TutorialStep.content`, with `TutorialStep.markdown` and `TutorialMarkdown`
using the core's `MarkdownText`), Previous and Next — Finish on the last step,
from `TutorialCopy.finish` — and the top-right close that asks before skipping.
Above the title it shows where the run is (`TutorialCopy.progress`), counting
consecutive steps with one `TutorialStep.chapter` as one, so a step can be a
single interaction while the tutorial reads as a few steps.
The question is the guide's own, over its own barrier: a dialog on a route
would sit under the guide. It holds the focus while it is up, so typing goes to
the question and not to a field the step behind it left live.
`showTutorial` answers how the run ended; a guide torn down before it finishes
or is skipped (its route gone, the app rebuilt without it) completes with no
outcome.

What the page may do is the step's `TutorialStepMode`. `blocked` dims the whole
window and takes every hit, the anchors only placing the window beside them.
`highlighted` leaves each anchor undimmed — a hole in the scrim — but taps stay
blocked, so the user sees what the step is about without being able to work it;
the anchors named in `TutorialStep.live` are the exception, lit and live the
way an `interactive` step's are, for a step that shows several things and lets
the user work one of them.
`interactive` cuts the hole and lets taps through it: each anchor takes taps
and typing, and everything else still takes the hit — the gap between two
anchors included. A hole is as round as the widget behind it says it is
(`Anchor.radius`, taken from `Corners`; past half the box, a pill or a
circle), and the hit test follows the same shape as the paint.

The focus is held the same way. `TutorialGuide` listens to the focus manager
and takes the focus back whenever it lands anywhere but the guide or an
interactive step's anchor, so nothing else on the page can be reached by
clicking or by tabbing, and turning a step returns the focus to the guide.

A step anchors to widgets by id (`TutorialStep.anchors`): `Anchor` (the
core's, re-exported here, so a dialog can carry one too) registers its element
in `Anchors`, and the guide measures them after layout and sits below,
above, or beside the box they make together, clamped inside the window; where
no side fits whole — anchors spread across the window — it takes the side that
covers the least of that box. A step with no anchor on screen centres the
guide. An anchor reports itself again when
it is laid out to a box it was not at — a composer growing as the user types —
and the guide re-measures, so a hole and a guide follow what they point at. An
anchor that sits past the edge of a scrollable holding it is scrolled into view
as it arrives, and again as the step comes up (a list longer than the window
runs past it, and the page under the guide cannot be scrolled by hand); the
scrollable must lay its rows out, since an anchor no one has built is no
anchor. Several anchors may carry one id — the entries of the composer's menu
do — and its box is then the one that covers them all. A step never has a hole
without an anchor, whatever its mode.

A step can wait on the user or on the app. `TutorialStep.passesOn` names a
`TutorialSignal` and keeps Next disabled until the app calls
`TutorialSignals.fire` with it while that step is up; once passed it stays
passed, so walking back to it leaves Next open. `TutorialStep.awaits` names an
anchor instead and keeps Next disabled until that anchor is on screen — for a
step whose click brings up what the next step points at. `TutorialStep.advance`
turns the guide to the next step by itself the moment that gate opens, for a
click whose result is the next step's subject; arriving at the step, or walking
back to it, with the gate already open does not turn it. `TutorialStep.onShown`
runs with the guide's own context when the step comes up — a context in the root
overlay, from which the app reaches the navigator and its containers — so it can
put the page in the state the step describes. The signals are the front end's to name and fire — the package knows
none of them. The window's words come from `TutorialCopy`, supplied by the
front end too, so the package carries no application strings.
