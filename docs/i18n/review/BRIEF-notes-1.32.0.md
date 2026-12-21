# Review brief: release notes 1.32.0 and the strings added since 1.31.0

You are an independent, native-level reviewer of one language. Two texts, both under
`C:\Users\fab\Dropbox\PC\F\Estudo\Tecnologia\makapix-app\`. Read `docs\i18n\GLOSSARY.md` first.

**1. The release notes** ("What's New" in Google Play and the App Store): the English source is
`distribution\whatsnew\whatsnew-en-US`, the translation `distribution\whatsnew\whatsnew-<code>`
(your prompt names it). Hard limit: 500 characters. Tool, option, menu and page names must be the
ones the app shows (`app\lib\l10n\app_<lang>.arb`: `fileMyDrawings`, `fileOpen`, `ioImportFile`,
`fileOpenPhotos`, `ioImportPhotos`, `importKeepLayers`, `importDestFrames`, `importDestLayers`,
`menuFrames`, `framesPageTitle`, `optSlow`, `toolLine`, `toolShape`, `toolGradient`,
`toolSelect`). Check meaning against the English, naturalness, grammar and the punctuation
conventions of the language. Notes are plain and factual, not advertising. What the bullets mean:

- Import brings outside content into the drawing that is open. The source is a file or one of
  the artist's own drawings kept in the app ("My Drawings"). When it has several frames the
  artist picks which ones; a source that has layers can keep them; the frames arrive either as
  new frames of the animation or as new layers on the frames already there.
- "Open" (a picture becomes a new drawing) and "Import" (it joins the open drawing) can now take
  a picture from the phone's photo library. "Open" and "Import" are the two commands' names.
  A photo too large for the app is reduced in size automatically.
- The Frames page (the full-screen list of the animation's frames) can save the selected frames
  as a file, or export them as an animation, instead of the whole drawing.
- "Slow" is a chip (a small on/off button in the tool options row) that makes a drag move the
  thing being drawn less than the finger, for fine control. It already existed on other tools
  and is now also on the Line, Shape, Gradient and Select tools.
- "Plus polishes" means small improvements.

**2. The app strings added or changed since 1.31.0**, in `app\lib\l10n\app_<lang>.arb`, against
`app\lib\l10n\app_en.arb`. Each English entry has an `@key` description that says where the
string appears and what constrains it: read it before judging. The keys:

Import, frame sets, photos: `fileOpenPhotos` `ioImportFile` `ioImportPhotos`
`ioImportMyDrawings` `importFromDrawingsTitle` `importPickFramesTitle` `importPickIdleHint`
`importKeepLayers` `importKeepLayersOff` `importLayersKeptNote` `importLayersTooLarge`
`importAddAs` `importDestFrames` `importDestLayers` `importAfterFrame` `importReplacesBlank`
`importLayerCap` `importFrameCap` `importReducedNote` `photoName` `fileSaveFrames`
`sectionSaveExport` `framesSaveAsMkpx` `framesSaveAsMkpxSub` `framesNewDrawing`
`framesNewDrawingDone` `framesExportAs` `framesExportHiddenOnly` `menuShareLayers`

Moderator dashboard (seen by moderators only): every key that starts with `modTab`, `overview`,
`pending`, `modSource`, `review`, `act`, `metric` or `metrics`, plus `modColors`.

Others: `handleTooManyMarks` `commonUndo`

"Photos" is the phone's own photo library; it must not read as "My Drawings", the app's library
of the artist's drawings. A "frame" is one image of the animation, a "layer" one sheet of a
frame. `.mkpx` is the app's file format and stays as it is. A "player" is a physical pixel-art
display that shows artworks; an "impression" is one showing of an artwork on a player.

Check meaning, naturalness, grammar, plurals, placeholders kept intact, and consistency with the
words the same ARB already uses for the same thing (search the ARB before you call something
inconsistent, and count the occurrences on both sides). Buttons, chips and menu rows are narrow:
say so when a proposal is longer than the current text.

Report only real problems. Do not rewrite for taste. Change no file. Reply with: a table
`| text or key | severity (high/medium/low) | problem | current | proposed final text |`, the
character count of the notes after your proposals, and one line of verdict. If there is nothing
to fix, say so in one line.
