# A drawing keeps its link to its Club post

**Accepted and built 2026-12-19, unreleased.** The decision to store the link is the user's; how it is
stored is mine.

A drawing opened from a Club artwork (Edit / Remix) is linked to that post: publishing it offers
**Replace** to the post's owner and fills in the remix text. The link lived only in the editor's memory
while the drawing was open. It was gone as soon as the artist opened another drawing or restarted the
app, after which the same drawing could only be posted as new. It also could not be given to a drawing
made by "New drawing from frames" (ADR 0098), which is never opened when it is made.

## Decision

**1. The link is stored with the drawing**, in its `meta.json`, and read back whenever the drawing
is opened: from My Drawings, and when the app starts on it. A drawing made from frames of a linked
drawing gets the same link. A drawing opened from a file, or started new, has none, as before.

**2. Ownership is stored as the account, never as a yes.** The file says which account owned the
post when it was opened; Replace is offered only while that same account is signed in, and the
question is asked again each time the drawing is posted. A stored "is the owner" read back under
another account, on a shared phone or after a switch of accounts, would have offered Replace on
someone else's post.

**3. The rest of the link is a snapshot.** The post's title, whether it has a layers file and when it
was last listed are what they were when the artwork was opened. They only word the publish page; the
server decides what a Replace may do, and a post that has since been deleted is refused there.

## Consequences

- Replace now survives a restart, which it did not before for any drawing.
- The link is in `meta.json`, not in the `.mkpx`: a drawing saved to a file and opened again is a
  new drawing without it. Its parents are in the file and still travel.
- `meta.json` gained an optional `club` entry; a file without it reads as before.
