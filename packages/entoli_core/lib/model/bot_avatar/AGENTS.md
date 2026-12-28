# Bot Avatars

An agent's face can be a Bot Avatar instead of a photo: an object with two eyes,
drawn live with implied volume, that idles, thinks and is happy. The format and
the engine are
[Open Bot Avatar](https://github.com/DominikScholz/open-bot-avatar)'s, MIT,
ported to Dart here; its licence is an asset
(`packages/entoli_app/assets/bot_avatars/open-bot-avatar/LICENSE.txt`) read into
the licence page by `registerBotAvatarLicence`.

## The spec

A definition is geometry only — one SVG path in a 0..100 box and where the
eye pair sits — held to the upstream contract (`docs/avatar-contract.md`,
version 1) by `BotAvatarDefinition.validate`, which is the only way to get a
`BotAvatarDefinition`: a held one is normalised, its path rebuilt from
numbers, and it carries the analysis of its path validating it made, so
nothing parses it twice. `BotAvatarSpec` is what an agent wears: a definition
plus its colour, `{"definition": …, "color": "#rrggbb"}`; the eyes are the
reference's near-black ink. The definition rides inside the spec rather than by id, so an
agent keeps its shape when the import it came from is deleted, and a spec
copied to another device needs nothing else.

An agent's spec is `<name>.avatar.json` beside its `.md`, the photo's
sibling (`agentAvatarPath`). The two are one face held two ways: a save
writes one and takes the other away, a rename moves both, a delete removes
both, and where a rung somehow holds both the avatar wins. `AgentFace`
(`packages/entoli_core/lib/model/agent_face.dart`) is the sealed answer the
reader gives — `AgentPhoto` or `AgentBot` — and `AgentPictureImage` draws
either.

The app's own agents wear faces the same way: `<name>.avatar.json` beside
the bundled `<name>.md` under `assets/prompts/projects/<project>/agents/`
(Athena is a marble-white owl, after the owl in the main art; explore is
the orange magnifier, general a violet robot head).
`tool/gen_bundled_skills.dart` embeds them as `bundledAgentFaces`, refusing
one that fails the spec or has no `.md`, and `readAgentPicture` falls back to
one within each rung, below a face on disk there — so a user who gives
explore a picture of their own sees theirs.

## The presets, and the user's

Entoli's own presets are `packages/entoli_app/assets/bot_avatars/presets.json`,
empty for now and offered first. What came from upstream keeps its own
directory, with its licence:
`packages/entoli_app/assets/bot_avatars/open-bot-avatar/presets.json`, one spec
per upstream starter and gallery entry, in its upstream colour, read through
`BotAvatarSpec.fromJson` like any other spec — a preset that fails the contract
is skipped with a line. It was generated from the upstream repo at `dadfac3e`
(`packages/core/src/examples.ts` and `gallery/*.json` with
`gallery/colors.json`); refresh it the same way rather than by hand.

What the user imports is `<dataDir>/bot_avatars.json`, a list of
definitions (`BotAvatarLibrary`, served by `importedBotAvatarsProvider`).
App-wide, not per project, since any project's agent may wear one; an
import of an id already there replaces it. An import's own colour is a
bright palette colour hashed from its id (`BotPalette.ownColour`), as the
reference does.

## The engine

The files map one to one onto upstream's `packages/core/src`:

- `path.dart` — the restricted SVG path parser and flattener (`path.ts`).
- `definition.dart` — the validator, body analysis and eye fit
  (`validate.ts`).
- `contour.dart` — marching squares and loop simplification (`contour.ts`).
- `volume.dart` — the implied volume (`volume.ts`): each filled subpath is a
  part, inflated or revolved, cut once into z-slices and x-slices.
- `pose.dart` — the pose model, mood blending, pointer follow and the
  animator (`motion.ts`, `mood.ts`, `follow.ts`, `animator.ts`).
- `frame.dart` — `avatarFrame` from `render.ts`: one frame as projected
  slices and eyes, back to front. `PreparedBotAvatar` caches the volume by
  definition, since building it is the expensive part; a part keeps only
  what a frame draws, its height field staying with the build.

What is not ported: the SVG and CSS-3D renderers (Flutter paints the frame
itself), the seam and face-room checks only the upstream strict validator runs,
the slice-thinning that exists for CSS layer counts, and the `depth` option —
every avatar is drawn at the reference's natural depth. A slice keeps its
polygons instead of a `d` string; the painter builds one `ui.Path` per set of
loops the first time it is drawn (an `Expando` on the loops, which a level's
front and back copies share). Arithmetic follows the reference line for line —
the 32-bit hash and noise included — so a pose is the reference's pose, with one
deliberate exception: following a target below tips the face down by 0.45 rad
where the reference uses 0.18 both ways, since from the reference's tipped-up
resting view that barely left level; it has not been checked frame for frame
against the TypeScript, only for shape (every preset draws a body and two eyes
in every mood; see `packages/entoli_app/test/domain/bot_avatar_test.dart`).

## On screen

See `packages/entoli_core/lib/model/bot_avatar/on-screen.md` — "On screen". Read
it when changing how a Bot Avatar is drawn live or still, how it settles or
waits off screen, or the avatar editor.
