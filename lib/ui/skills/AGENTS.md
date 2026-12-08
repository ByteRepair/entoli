# The skill page

**One page shows a skill, wherever it comes from** (`skill_view.dart`). It is
put together from two objects, and the page itself knows neither kind:

- **A `SkillSource` reads the skill.** `LibrarySkill` is one the library
  serves (this project's own, a bundled preset, the default project's);
  `InstallableSkill` is one not yet installed: `PickedSkill`, a `.skill` file
  Import picked; `DraftedSkill`, one a turn packaged; `MarketplaceSkill`, a
  marketplace entry, fetched at open or carried whole by a link. Each loads
  itself into a `SkillContent` and says what the page shows where it could
  not: a marketplace that would not answer is `Unreachable` with Try again.
- **A `SkillAction` draws and runs its own control.** `EditSkill` opens the
  workspace explorer over the skill's folder (`skillEditorRoute`) and reads
  the page again once it is left; `InstallSkill` is `InstallRow`, the project
  picker beside the button, owning what it installs and where, or the reason
  there is nothing to install.

The pairs that make sense are the page's two constructors,
`SkillViewPage.library` (Edit where the skill is the project's own and its
directory writable) and `SkillViewPage.install`, so Edit on a skill not yet
installed cannot be written. The settings rows open the first; Import, a
drafted skill and a marketplace or shared-link skill open the second, Import
saying Import and landing in the page's project unless it is the app's page.

It is laid out as Morning Edition reads one thing (`lib/ui/widgets/reading_page.dart`,
shared with the marketplace): the name in the bar and nowhere else; a pill
for where it came from only where that is not the project's own (Inherited,
Bundled, Not loaded, External); what it is for, in its source's words over
its SKILL.md's; the action; what does not conform to the Agent Skills spec,
which is where a skill the loader skipped says why; Details, one fact a
label, its source's over its frontmatter's; Cards, each of the skill's cards
drawn; a README where the source has one; the SKILL.md rendered; its other
files.

**Cards** are `CardPreview`s (`packages/entoli_core/lib/model/cards/card_preview.dart`):
each card's data is the JSON object its SKILL.md gives under the metadata key
`card-<name>`, or `CardLayout.sampleData` (every field `AAAAA`, every list
two items) where it gives none or gives something that is not an object,
which the caption says. They are drawn by the chat's own `drawLayout` with
nothing to write to, so a dynamic card moves in memory. A key that is drawn
is left out of Details.

**New skill** (`new_skill_page.dart`) asks for a name and a description,
writes the SKILL.md and gives way to the same explorer. The skills directory
is read-only between the app's writes, so each of the explorer's writes
runs through its `writeGuard`, `SkillFiles.whileWritable`, unlocked for that
write alone.
