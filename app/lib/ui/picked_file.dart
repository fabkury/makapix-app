// Cleaning up after the photo picker on iOS.
//
// For a picture picked from the photo library, the file_picker plugin copies it into the app's
// `Documents/picked_images` and never removes it (its `clearTemporaryFiles` empties another
// folder). Every pick would leave a full-size photo behind, so the copy is deleted once read.
import 'dart:io';

/// Whether [path] is a copy the plugin made of a picked photo.
bool isPickedPhotoCopy(String path) => path.replaceAll('\\', '/').contains('/picked_images/');

/// Deletes the plugin's copy of a picked photo. Does nothing for any other path, and never throws:
/// a copy that cannot be deleted is only wasted space.
Future<void> discardPickedPhotoCopy(String? path) async {
  if (path == null || !isPickedPhotoCopy(path)) return;
  try {
    await File(path).delete();
  } catch (_) {}
}
