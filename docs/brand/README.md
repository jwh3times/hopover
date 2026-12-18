# The Hopover brand

The hare, its colours, the line icons and the campaign copy, from brand kit 1.1. Start with
[Hopover-Brand-Guide.pdf](Hopover-Brand-Guide.pdf); this page is the short version, and says where
each part lives in the repository.

## The mark

A hare leaping right, white on a Leap blue tile. Keep it facing right, on a solid field, with clear
space of a quarter of the tile around it; the smallest tile is 16 px, the smallest lockup (tile and
name) 112 px.

- [`ui/favicon.svg`](../../ui/favicon.svg) is the mark's one source for the app: the page carries it
  inline as its favicon and in its header, and `ui/icons/Render-Icons.ps1` renders the PNG set and
  `favicon.ico` from it (`tests/Icons.Tests.ps1` holds the page's two copies to it and checks the
  renders' sizes). In a dark theme the tile turns Sky and the hare Midnight.
- The website keeps its own copies in [`site/img/`](../../site/img/) (its favicon, and the app's
  renders) and its lockup in [`site/partials/lockup.svg`](../../site/partials/lockup.svg);
  `site/build.test.mjs` holds them to `ui/favicon.svg`.
- [`identity/`](identity/) holds the lockups and the mark on its own, each in four settings:
  `primary` (pale surfaces), `reverse` (dark surfaces), `ink` (one colour) and `white` (on Leap).
  Use `mark-primary.svg` for avatars.

## Colour

| Name | Hex | Use |
| --- | --- | --- |
| Leap | `#254FEB` | Primary actions, links, the mark's tile |
| Midnight | `#101C37` | Text |
| Sky | `#8FAFFF` | The accent in dark themes |
| Ice | `#EAF0FF` | Selection |
| Folder | `#FFCF51` | Illustrations only, never a warning |
| Passed | `#176342` | A check that passed |
| Review | `#864900` | Something to look at |
| Blocked | `#B42326` | Stop here |

[`tokens.css`](tokens.css) and [`tokens.json`](tokens.json) give every colour for light and dark under
the page's own variable names, which `ui/index.html` uses; [`contrast.csv`](contrast.csv) measures
each text colour against its backgrounds. Use `--muted` for descriptive text and for the outline of a
control, and `--border` for decorative lines only.

## Type, spacing and icons

The app stays offline on system fonts (Segoe UI, Cascadia Mono) at a 1.45 line height. Campaigns and
the website use DM Sans and DM Mono. Space by 4, 8, 12, 16, 24 or 32 px; round controls by 6 px and
panels by 12 px (the page's cards, forms, groups, tables and dialogs; its message boxes take 8 px).

[`interface/`](interface/) holds 16 line icons on a 24 px grid with rounded 1.9 px strokes, drawn in
`currentColor`. Pair each with visible text, hide it from screen readers (`aria-hidden="true"`), keep
a 3 px accent focus ring with a 3 px gap, and never let colour alone carry a result. The page draws
the ones it uses from `ICONS` in `ui/index.html`.

## Words

[`campaign/copy.md`](campaign/copy.md) has the line ("Fresh install. Familiar PC."), the landing
page, social and email copy, and the editorial notes: "Back up" is the action and "Backup" the saved
item, "Check I'm ready" stays whole, and nothing promises disk imaging, every app on Linux, forgotten
passwords or sign-ins carried over. A Backup made on Linux covers less than one made on Windows: say
so where it matters.

[`campaign/`](campaign/) also has the README banner, the social card (link previews) and the GitHub
preview (the image for the repository's social preview, which is set in GitHub's repository
settings, not from a file here).
