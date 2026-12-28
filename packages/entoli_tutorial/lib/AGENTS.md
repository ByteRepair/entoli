# The tutorial

`entoli_tutorial` is the guided tutorial's floating guide windows. `showTutorial`
pushes a transparent route over the app; the route owns the session count
(`TutorialSession`), so the app's key handler and menus stand down while it is
up. `TutorialGuide` draws the current `TutorialStep`: its title, content
(`TutorialStep.content`, with `TutorialStep.markdown` and `TutorialMarkdown`
using the core's `MarkdownText`), Previous and Next, and the top-right close
that confirms before skipping.

The guide is the barrier, not the route: the route lays none of its own, so a
`ModalBarrier` cannot swallow the taps an interactive step means for the page
under it. A plain step dims the window with one and blocks everything. A step
with `interactive: true` dims it around a hole per anchor instead: each anchor
takes taps and typing, and everything else still takes the hit — the gap
between two anchors included. A hole is as round as the widget behind it says
it is (`TutorialAnchor.radius`, taken from `Corners`; past half the box, a pill
or a circle), and the hit test follows the same shape as the paint.

The focus is held the same way. `TutorialGuide` listens to the focus manager
and takes the focus back whenever it lands anywhere but the guide or an
interactive step's anchor, so nothing else on the page can be reached by
clicking or by tabbing, and turning a step returns the focus to the guide.

A step anchors to widgets by id (`TutorialStep.anchors`): `TutorialAnchor`
registers its key in `TutorialAnchors`, and the guide measures them after
layout and sits below, above, or beside the box they make together, clamped
inside the window; a step with no anchor on screen centres the guide, and an
interactive step with none blocks the page like a plain one.

A step can also wait on the app. `TutorialStep.passesOn` names a `TutorialSignal`
and keeps Next disabled until the app calls `TutorialSignals.fire` with it while
that step is up; once passed it stays passed, so walking back to it leaves Next
open. The signals are the front end's to name and fire — the package knows none
of them. The window's words come from `TutorialCopy`, supplied by the front end
too, so the package carries no application strings.
