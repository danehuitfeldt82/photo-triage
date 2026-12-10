PHOTO TRIAGE
============

A small offline Mac app for working through a folder of photos, one at a
time: press B to move a photo to a bin folder, or K to keep it in a project
with optional tags. Nothing is ever deleted and nothing is ever overwritten.

Requires macOS 12 or later. Runs on Apple silicon and Intel Macs.
No network access, no accounts, no analytics.


OPENING IT THE FIRST TIME
-------------------------
This app is not from the App Store and is not notarized by Apple, so the
first time you open it macOS will ask you to confirm:

  1. Move "Photo Triage.app" out of the unzipped folder to wherever you want
     to keep it (for example a folder in Documents, or Applications).
  2. Control-click (or right-click) the app and choose Open.
  3. In the dialog that appears, click Open.

On macOS 15 and later, if there is no Open button in that dialog: click
Done, open System Settings > Privacy & Security, scroll down to the message
about Photo Triage, and click Open Anyway.

You only need to do this once. You do not need to turn off any security
settings.

macOS may also ask for permission the first time you pick a photo folder in
Desktop, Documents, Downloads or on an external drive. That is the normal
macOS folder-access prompt.


HOW IT WORKS
------------
1. First launch shows a setup window with three starter projects (Remys,
   King Tea, Hai Hai). Rename, add or remove them, then click Done.
   (Here and in Preferences, changes are saved only when you click Done;
   Cancel leaves everything as it was.)
2. Choose a photo folder (Command-O). The app shows each image that sits
   directly in that folder. Subfolders are never looked into.
3. For each photo:

     B              Bin: move the photo into the bin folder
     K              Keep: pick a project (1-9, or arrows + Return), then
                    optionally type or pick tags, then Return
     S, Right, Space  Skip: leave the photo where it is
     Left           Go back to the previous skipped photo
     Command-Z      Undo the last Bin / Keep / Skip (repeatable)
     Esc            Cancel the Keep chooser; nothing is moved

   Other keys: Command-O choose folder, Command-R rescan, Shift-Command-R
   reveal in Finder, Command-comma Preferences, Command-/ key list.

Kept photos are moved into a folder named after the project, inside the
photo folder, and renamed:

     Project -- tag1 -- tag2 -- original-name.jpg

Binned photos are moved, with their original name, into a folder called
"Bin" inside the photo folder (or one folder of your choice, set in
Preferences). The bin is an ordinary folder: empty it yourself in Finder
when you are sure.


GOOD TO KNOW
------------
* If a file name is already taken, " (2)", " (3)" ... is added. Existing
  files are never replaced.
* Renaming or removing a project or tag only affects photos you keep from
  then on. Folders and files that already exist are left exactly as they
  are (so a renamed project gets a new folder next to the old one).
* Tags are lowercase with hyphens: "Golden Hour" becomes "golden-hour".
  Tags exist only in file names; there is no database or search index.
* Project folders are created the first time you keep a photo in them.
* Undo history and the counters start fresh each time you choose or rescan
  a folder.


SETTINGS
--------
Projects, tags and the bin choice are stored in one readable file:

     Photo Triage Settings.json

It is kept next to the app whenever that folder is writable, so copying the
app and that file together to another Mac carries everything across. If the
folder is not writable, the file goes to
~/Library/Application Support/Photo Triage/ instead. Preferences shows
exactly where the file is, and lets you move, export and import it.

If you chose a specific bin folder, that is stored as a full path and may
need to be chosen again on another Mac.

If the settings file is ever damaged, the app tells you and leaves the file
untouched; it will not overwrite it.
