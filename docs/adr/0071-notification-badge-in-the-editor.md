# The editor shows unread Club notifications as a badge on its menu button

**Decided and implemented 2026-12-06** (user request; one question round). Shell only:
`editorUnreadProvider` (`app/lib/club/state/notifications_providers.dart`), `UnreadBadge`
(`app/lib/club/ui/unread_badge.dart`), the ☰ button, its menu and the View submenu
(`app/lib/editor/editor_page.timeline.dart`). No engine, server, `.mkpx` or journal change.
Tests: `app/test_engine/editor_club_badge_test.dart`, `app/test/editor_unread_provider_test.dart`.

**Why.** Many members draw for hours at a time. While the app is on screen the OS shows no
notification (ADR 0062: the live stream already delivered the item, so the push is
suppressed), and the editor had no indicator of its own. Someone drawing learned of a comment
only on going back to the Club.

**What.**

- The editor's ☰ button carries the count of unread Club notifications, in the same red pill as
  the Club bell (capped at "99+"). No count, no badge.
- Both "Exit to Club" rows, the one at the bottom of the ☰ menu and the one in its Social
  submenu, carry the same badge, so the number on the button points at the way to it.
- ☰ → View → **Notification badge: on / off** turns it off. On by default; the choice is kept
  per device (`editor_club_badge_v1`).
- There is no sound, no banner and nothing over the canvas.

**User decisions (2026-12-06).**

- **A count, not a dot.** Offered a plain dot as the calmer choice; the user kept the number.
- **Every unread notification counts**, reactions included: the same total as the Club bell
  and the app icon. Declined: a count without reactions, which the app would have had to keep
  itself (the server gives one total) and which would disagree with the bell.
- **"Exit to Club" goes where it always went**, the Club home, where the bell shows the same
  number. Declined: opening the Notifications page directly when the row has a badge.
  (Amended 2026-12-07, below: the row still does, and the badge on it is now its own button.)
- **The setting lives in the editor's View menu**, not in the Club's Settings: the editor is
  reachable without ever opening those.

**Amendment, 2026-12-07: the badge on an "Exit to Club" row opens Notifications** (user
request; one question round).

- Tapping either "Exit to Club" row still leaves for the Club home. Tapping the badge on the
  row leaves for the Club's Notifications page instead.
- The badge's tap area is a 48 px square at the right end of the row; the pill alone is about
  15 px wide. Declined: only the pill reacting.
- The badge on the ☰ button is not a button: a tap there opens the menu, as before. Declined:
  that badge skipping the menu, because it overlaps the button's corner.
- The Notifications page opens over the Club home, so Back shows the Club. Declined: Back
  returning to the drawing.
- How: the editor puts an empty `PushOpen` in `pendingPushOpenProvider` and asks the shell for
  the Club. This is the path of a tapped OS push (ADR 0062), and a push that names no artwork
  or profile opens the Notifications page. Nothing is marked read by the tap; the page does
  that, as it always has. No new string: a screen reader reads the badge as a button with the
  label it already had.

**How it reads the count.** The editor watches `editorUnreadProvider` and never
`unreadCountProvider` itself. That provider is zero for a signed-out install without creating
the count, its 60 s poll, or the live stream, so someone who only draws still makes no
request. The badge is its own `Consumer`: a new notification rebuilds the pill, not the
editor. While the setting is off nothing in the editor watches the provider.

**Consequences.**

- A signed-in member whose app opens straight into the editor (ADR 0035) now holds the Club's
  live stream open while drawing, with the setting on. Before, the stream started only once the
  Club home had been shown in that run of the app; after that it was already kept through
  editor sessions. The battery cost of this has not been measured.
- The count the editor shows drops only when the member reads their notifications in the Club.
- The editor's tests leave the provider at zero (the harness signs nobody in) or override it;
  a test must not make the editor watch `unreadCountProvider` directly.
