# The tutorial

`entoli_tutorial` is the guided tutorial's floating guide windows. `showTutorial`
pushes a transparent route over the app with a full-window `ModalBarrier`; the
route owns the session count (`TutorialSession`), so the app's key handler and
menus stand down while it is up. `TutorialGuide` draws the current
`TutorialStep`: its title, content (`TutorialStep.content`, with
`TutorialStep.markdown` and `TutorialMarkdown` using the core's `MarkdownText`),
Previous and Next, and the top-right close that confirms before skipping.

A step anchors to a widget by id: `TutorialAnchor` registers its key in
`TutorialAnchors`, and the guide measures it after layout and sits below,
above, or beside it, clamped inside the window; a step with no anchor centres
the guide. The window's words come from `TutorialCopy`, supplied by the front
end so the package carries no application strings.
