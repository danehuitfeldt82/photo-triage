# Photo Triage

Photo Triage is a free, offline Mac app for quickly sorting photos that are
already stored in a folder on your computer.

Open a folder and work through one photo at a time:

- **B** moves the photo into a bin folder
- **K** keeps it in a project folder and optionally adds tags to its filename

The app never deletes a photo and never overwrites an existing file. Undo is
available with Command-Z.

Kept photos are renamed so macOS Finder and Spotlight can search them:

    Remys -- logo -- v2 -- DSC1234.jpg

There is no account, cloud service, analytics, or network connection.

## Download

Download the latest ready-to-use Mac app from
[Releases](../../releases/latest). It works on Apple silicon and Intel Macs
running macOS 12 or later.

The app is not notarized by Apple. The first time you open it, Control-click
the app and choose **Open**, then click **Open** in the confirmation.

## How to use it

1. Edit the starter projects, or add your own. Each project becomes a folder.
2. Choose where the bin folder should live. By default it is a `Bin` folder
   inside the photo folder you select.
3. Press Command-O and choose a folder of photos. Start with a duplicate folder
   while learning the app, because it moves your original files.
4. Sort each photo:

   - `B` — move it to the bin
   - `K` — choose a project, add optional tags, then save
   - `S`, Right arrow, or Space — skip it
   - Left arrow — return to a skipped photo
   - Command-Z — undo the last action
   - Escape — cancel without moving anything

Only image files directly inside the selected folder are processed. Files in
subfolders are left alone.

Tags are stored only in filenames. Each project remembers tags you have used
and offers them as you type. Renaming or deleting a saved tag changes future
suggestions only; it does not rewrite existing filenames.

## Build it yourself

Photo Triage is written in Swift and uses only the Xcode Command Line Tools:

    ./build.sh

The finished app and ZIP are created in `dist/`.

## Licence

Photo Triage is free and open source under the MIT Licence. See `LICENSE`.
