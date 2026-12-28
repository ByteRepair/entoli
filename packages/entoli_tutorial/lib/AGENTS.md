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
with `interactive: true` dims it around a hole over the anchor instead: the
anchor takes taps and typing, and the rest of the window still takes the hit.

The focus is held the same way. `TutorialGuide` listens to the focus manager
and takes the focus back whenever it lands anywhere but the guide or an
interactive step's anchor, so nothing else on the page can be reached by
clicking or by tabbing, and turning a step returns the focus to the guide.

A step anchors to a widget by id: `TutorialAnchor` registers its key in
`TutorialAnchors`, and the guide measures it after layout and sits below,
above, or beside it, clamped inside the window; a step with no anchor centres
the guide, and an interactive step with no anchor on screen blocks the page
like a plain one. The window's words come from `TutorialCopy`, supplied by the
front end so the package carries no application strings.
