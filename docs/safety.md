Back to the [README](../README.md). For the record of past mistakes, see [safety-notes.md](safety-notes.md).

# How TidyMac stays safe

- Files go to the Trash instead of being deleted, except items already in a Trash bin and removals that need your administrator password, which have no Trash to go to.
- The executor refuses to trash anything outside your home folder, apart from apps in the Applications folder. A symbolic link counts as where it really leads.
- Removals that skip the Trash outside your home folder are limited to a fixed list: Trash bins, app bundles, system caches and logs, and what apps install in `/Library`. Apple's own items there are left alone, apart from logs.
- Before any removal, a last check refuses system folders, other users' files and the live data of iCloud sync, including through symbolic links. Items macOS protects (SIP, locked files) are not offered, so no password is asked for a removal that cannot work.
- A duplicate only goes to the Trash after both files are read again, to confirm the copy being kept is still there, separate and identical. Hard links are not counted as duplicates.
- Nothing is removed until you review the results and confirm. The one exception is an Automations rule you set to clean automatically: it moves what its categories preselect and mark Safe to the Trash. It never deletes for good: a rule that includes Trash Bins always asks first.
- An update is only installed when its app identifier, signature, developer and notarization check out, and only when TidyMac quits or you ask for it. Nothing is installed unless you turn that on or click Install and Restart.
- TidyMac does not scan for malware. It flags launch items with traits common to adware (an unsigned program, a hidden or temporary location) and shows the version of XProtect, Apple's built-in protection.
- Language files and universal binaries inside app bundles are left alone, since changing them breaks code signatures.
