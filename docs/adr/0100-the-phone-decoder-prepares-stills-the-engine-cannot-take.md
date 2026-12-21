# The phone's decoder prepares stills the engine cannot take

**Accepted 2026-12-21.** The decisions are the user's (design interview of that day, after a request
from a Club artist on iPhone); what is marked **(mine)** is not. Record of the feature:
`docs/import-export/DESIGN.md`, "Photos".

Until now the engine's decoder (`crates/codec`) was the only thing that read a picture's pixels on
the way into a drawing. It reads PNG, GIF, APNG, WebP, JPEG and BMP, and refuses anything over 4096
pixels on a side. Flutter's decoder was used only to size a picture and to preview it.

Two kinds of ordinary pictures fall outside that:

- **Camera photos are too big.** iPhones since the 15 take 5712×4284 by default, and up to
  8064×6048. Open refused them at once; Import let the artist go through its dialog and the Crop page
  and refused at the last step.
- **Camera photos are often HEIC**, which the engine does not read and the phone does.

Both became the common case with "Open from photos…" and "Import from photos…", which open the phone's
photo library instead of its file browser. On iPhone the file browser cannot reach that library at all.

## Decision

**1. A still the engine cannot take is prepared by the phone's decoder.** When a picture has one
frame and is over 4096 on a side, or is in a format the engine does not read, the app decodes it with
Flutter, at a reduced size when it is too big, and hands the engine a PNG of the result. The engine
remains the only decoder for everything it can read itself, and for every animation.

**2. Import reduces a too-big still to 2048 on its longest side and says so.** The import dialog
shows the reduced size and a note with the original one. (Declined: 4096, which keeps more for a 1:1
crop at four times the memory; reducing without a note; refusing.)

**3. Open keeps asking.** A too-big still gets the "Open a smaller copy" dialog of ADR 0093 with its
real size, and the artist picks the size. The phone's decoder reduces to 4096 behind the dialog, and
the engine shrinks from there to the size picked. Nothing is shrunk without the artist's yes.
(Declined: keep refusing and point to Import.)

**4. It applies to every route, not only to Photos. (mine)** A big JPEG or a HEIC picked in the file
browser is prepared the same way, on Windows too where its decoder reads the file.

**5. Animations are not prepared. (mine)** One that is too big or in a format the engine does not
read is refused, now right after it is picked.

**6. Nothing that worked before changes. (mine)** A still the engine reads and that is within 4096
goes to the engine untouched, at its own size. In particular a large pixel-art sheet is not smoothed
on its way to a 1:1 crop. Only pictures that were refused before are prepared.

## Consequences

- **Which formats work now differs by device.** HEIC works where the system decodes it (iOS, recent
  Android), and not on Windows. The engine's formats work everywhere, as before.
- **The reduction is smooth**, done by the platform decoder, and is not byte-identical across
  devices. That is acceptable because an import is not a DSL verb: its result is stored in the
  drawing and the Journal cuts a chapter (ADR 0003), so nothing replays it.
- The preview of a too-big still is made from the prepared picture, so the import dialog no longer
  holds a full-size photo (about 195 MB for 48 megapixels).
- On iPhone the photo picker is asked for the compatible form of a picture, so a camera photo
  normally arrives as a JPEG and decision 1 is the second line, not the first.
- The engine and its limits are unchanged. `MAX_DIM` stays 4096.
