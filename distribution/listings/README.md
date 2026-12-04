# Store listings

The text of the store listings, one file per store language. **Not live**: the stores show what
was last uploaded, and these files reach them only when someone uploads them. User decision
2026-10-02: all eight go live together at the language flip (`docs/i18n/PLAN.md`, L4), the
corrected English included.

**Editor-first rewrite, 2026-12-03 (not live).** With the Wall store identity
(`docs/marketing/wall/`) the text was rewritten to lead with the Makapix Editor and its counts,
with Makapix Club second; it goes live with the next release, together with the new slides, and
still needs the user's approval before upload. Each language was reviewed independently
(`docs/i18n/review/wall-<lang>.md`), findings applied. Rules of this text: no superlatives, no
other app or platform named, no price word in the title, subtitle or short description, no em
dashes (Russian keeps the dash of an "X is Y" sentence), and the fonts credit line (VEXED is
CC BY 4.0) stays in the description.

## Google Play (`play/<code>.json`)

`title` (at most 30 characters), `shortDescription` (80), `fullDescription` (4,000). The title
is "Makapix Club" plus a tagline naming the editor ("Makapix Club: Pixel Art Editor"; French
says "Makapix Club - Pixel art", since "éditeur pixel art" does not fit). The description runs:
intro, MAKAPIX EDITOR, the replay, files, MAKAPIX CLUB, players, closing line, fonts credit,
languages. The translations
follow `docs/i18n/GLOSSARY.md`; Spanish is one text for both `es-419` and `es-ES`.

## App Store (`appstore/<locale>.json`)

Only the App Store's own fields: `subtitle` (at most 30 characters), `promotionalText` (170,
editable without a new version), `keywords` (100, comma-separated, no spaces, never repeating
words of the name or subtitle). The rest is shared so each text has one source:

- **description** = the Play `fullDescription` of the language `_play` names (user decision
  2026-10-02: the App Store uses Play's description; it also fixes the App Store's own stale
  "64 layers" and "256×256");
- **What's New** = `distribution/whatsnew/whatsnew-<_play>`;
- **screenshots** = `docs/marketing/wall/out/<lang>/appstore/` (iPhone 6.9") and `ipad/` (13"), built by
  `docs/marketing/wall/src/build.py` (not in git).

Locales: en-US, es-MX, es-ES, pt-BR, fr-FR, de-DE, ru, ja, zh-Hans. es-MX and es-ES share the
text but not the keywords: Mexico's storefront also indexes the en-US keywords, Spain's does not.
Subtitle: "Pixel art studio & community" (user decision 2026-12-03: the subtitle must name the
community, so the Editor-first rewrite keeps the earlier subtitle in every locale); Spanish and
Portuguese say "editor" where "estúdio" would not fit in 30 characters. The Play short
description names the community too. Promotional text: evergreen (user choice). Keywords are search terms
chosen per market, not translations.
