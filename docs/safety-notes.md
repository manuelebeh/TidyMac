# Safety notes

Every time TidyMac removed, or could have removed, something it should not have. Each entry names the test that would
catch it again. A lesson that is only written down is not done.

## 2026-12-07: A launch agent was called broken because its program was out of reach

Found in an internal review, no report. **Affected:** 1.0.0-rc.1, 1.0.0-rc.2 and 1.0.0-rc.3.

### What happened

TidyMac called a launch agent broken whenever it could not see its program, which is also the case for a program on an
unplugged drive or in a folder macOS keeps private. A broken agent was preselected, and an Automations rule with Broken
Login Items could stop and remove it with nobody watching.

### What could be lost

A background job that works again once the drive is back. Its file went to the Trash, so it could be put back until the
Trash was emptied.

### What changed

A program is missing only when the disk says there is no such file, its closest existing folder can be listed, and it is
neither on another drive nor in a private folder. For a job that starts an interpreter, the script is checked too. A
broken agent is never preselected, is "Check First", and automations no longer offer Broken Login Items.

### What catches it now

`Tests/TidyCoreTests/BrokenLaunchItemTests.swift`: `testWhatIsOutOfReachIsNotGone`,
`testLinksAreFollowedBeforeAnswering` and `testABrokenAgentIsNeverPreselectedNorUnattended`.

## 2026-12-07: One click and automations took what costs something to lose

Found in an internal review, no report. **Affected:** 1.0.0-rc.1, 1.0.0-rc.2 and 1.0.0-rc.3.

### What happened

TidyMac had one mark, "preselected", for two questions: is this worth removing, and can it be lost without harm. Full
Scan ticked the Trash, which empties for good, and duplicate downloads. An Automations rule set to clean automatically
with Xcode Junk deleted unavailable simulators.

### What could be lost

Files in a Trash that the user still meant to put back, after one click on Run. Simulators and the data of the apps
installed in them, with nobody watching.

### What changed

Each item has a level, "Safe" or "Check First", shown on its row. It is "Check First" unless an engine says losing it
costs nothing, and always for what is deleted for good. Full Scan only ticks safe items and lists the rest. A rule
cleans only safe items unless someone confirmed the list.

### What catches it now

`Tests/TidyCoreTests/SafetyLevelTests.swift`: `testAPermanentDeletionIsNeverSafe`, `testNothingIsSafeUnlessAnEngineSaysSo`,
`testFullScanOnlyTicksWhatIsSafe` and `testARuleWithNobodyWatchingOnlyCleansWhatIsSafe`.

## 2026-12-05: What went to the Trash was counted as freed space

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

After a cleanup, an uninstall or an automation, TidyMac added up the sizes of everything it had processed and called
it "freed", in History too. Most of it had only moved to the Trash, where it takes as much space as before.

### What could be lost

Nothing directly. But someone short of space could believe it was back, and trust a figure that was never read from
the disk.

### What changed

Three figures are kept apart: moved to the Trash, deleted for good, and the disk space measured after a deletion,
which is read from the volume's empty space (not counting purgeable space) and left out when it does not clear the
noise of other writing. Entries saved earlier are shown as not detailed.

### What catches it now

`Tests/TidyCoreTests/FreedSpaceTests.swift`: `testWhatGoesToTheTrashIsNotCountedAsDeleted`,
`testMovingToTheTrashClaimsNoSpace`, `testNothingIsClaimedForADeletionTooSmallToShow` and
`testNoCodeCallsASumOfSizesFreed`.

## 2026-12-05: Mail Attachments promised to keep edited files

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

The tool was described as removing attachments "while keeping modified files", and nothing told an edited copy from an
untouched one.

### What could be lost

An attachment edited and saved in Mail's folder, when it was the only copy and the user trusted the sentence and
selected everything. It went to the Trash.

### What changed

A copy is preselected only when neither it nor its folder was written since Mail created them, it is more than 30 days
old and Mail is closed. Edited ones are marked and left unselected. The same pass removed the other claims of the
interface that no code backed, such as removing malware.

### What catches it now

`Tests/TidyCoreTests/MailAttachmentsTests.swift`: `testEditedMailCopyIsNeverPreselected`,
`testFileSavedBesideAMailCopyKeepsIt` and `testMailFolderChangedLaterKeepsItsCopy`.
`Tests/TidyCoreTests/LocalizationTests.swift`: `testToolsPromiseNothingTheyDoNotDo`.

## 2026-12-05: A removed system agent kept running

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

Every launch item needing an administrator was stopped in the `system` domain, while an agent of
`/Library/LaunchAgents` lives in the domains of the logged-in users. The error was hidden and the plist removed with
`rm -f`. Removing a user agent did not check that it had stopped either.

### What could be lost

The plist of an item the user removed, for good. The job itself kept running until logout.

### What changed

The domain follows the folder, the job has to be gone from `launchctl print` before anything is removed, and a plist
removed as root is first copied to `~/Library/Application Support/TidyMac/Removed Launch Items`.

### What catches it now

`Tests/TidyCoreTests/LaunchItemRemovalTests.swift`: `testDomainFollowsTheFolder`,
`testRootScriptKeepsTheAgentThatStillRuns`, `testUserAgentThatStillRunsIsNotTrashed` and
`testRealAgentIsStoppedBeforeItsPlistGoes`.

## 2026-12-05: A cancelled uninstall left the app without its files

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

The app and its leftovers were removed in one pass. An app needing an administrator waited for the password prompt,
while its files in the home folder went to the Trash at once.

### What could be lost

Settings, containers and support files of an app that stayed installed, when the prompt was cancelled or the app could
not be moved. The files went to the Trash.

### What changed

The app is removed first, and its files only once nothing is left at its path. The administrator script checks the
same before touching system files, with a single password prompt.

### What catches it now

`Tests/TidyCoreTests/UninstallerOrderTests.swift`: `testCancelledPasswordKeepsEverything`,
`testLeftoversWaitForTheApp` and `testRootScriptSkipsLeftoversWhileAppIsThere`.

## 2026-12-05: Uninstalling an app took other apps' data

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

The Uninstaller took every `<id>.*` item and every vendor folder starting with the app's name, so Google Chrome
claimed the data of Chrome Beta and Canary. A name alone was enough in Application Support, so the Steam app claimed
`Application Support/Steam`, which holds the game library. Everything found was preselected.

### What could be lost

Profiles and settings of another release channel or product of the same vendor, and every installed Steam game. The
files went to the Trash.

### What changed

Preferences match by exact ID. Release channels, other installed apps, folders holding another app and the Steam
folder are never offered. Only exact-ID matches are preselected; apps that keep games, virtual machines or browser
profiles have their data unticked. When another copy of the app is installed, the data they share is
unticked too.

### What catches it now

`Tests/TidyCoreTests/UninstallerSiblingTests.swift`: `testChromeLeavesBetaAndCanary` and `testSteamLibraryNeverOffered`.

## 2026-12-05: Browser data could be removed under an open browser

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

Privacy asked to quit the browser but did not check it, and removed a database without its `-wal`, `-shm` and
`-journal` files. Chrome's cookies in `Network/Cookies` were not found.

### What could be lost

A browser database left damaged, or with part of the removed data coming back.

### What changed

The browser is asked to quit, and its data is left alone while it runs. A database goes with its journal files.

### What catches it now

`Tests/TidyCoreTests/PrivacyItemsTests.swift`: `testBrowserDataWaitsForItsBrowser` and `testDatabaseGoesWithItsJournals`.

## 2026-12-05: Privacy offered Firefox bookmarks as browsing history

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

Privacy listed Firefox's `places.sqlite` as "Browsing History". That file also holds the bookmarks, their tags and
keywords, and the list of downloads. Nothing was preselected, but the label did not say so.

### What could be lost

Bookmarks added since Firefox's last bookmark backup, and all tags and keywords, for anyone who selected it. The file
went to the Trash.

### What changed

`places.sqlite` is no longer offered. A row opens Firefox, which can clear history and keep bookmarks.

### What catches it now

`Tests/TidyCoreTests/PrivacyItemsTests.swift`: `testFirefoxHistoryIsNeverOffered`.

## 2026-12-05: Privacy offered the Finder sidebar favorites as recent items

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

Privacy listed every `.sfl` file of `com.apple.sharedfilelist` as "Recent Items Lists". That folder also keeps the
Finder sidebar favorites, favorite volumes, tags and iCloud items. Nothing was preselected, but the label did not say
which file was which.

### What could be lost

The Finder sidebar, favorite volumes and tags, for anyone who selected the whole list. The files went to the Trash.

### What changed

Only the recent applications, documents, servers and hosts lists are offered, plus one row for the apps' recent
documents. Links are skipped. The list service is restarted after a removal, as it would otherwise write the list back.

### What catches it now

`Tests/TidyCoreTests/RecentItemsTests.swift`: `testOnlyRecentListsAreOffered` and `testLinkedListsAreNotOffered`.

## 2026-12-05: Menu bar apps and Storage Map were never asked to quit

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

The quit sheet only looked at apps with a Dock icon, and Storage Map removed files without showing it at all.

### What could be lost

A running app could misbehave, or write back files, when they left under it. The files went to the Trash.

### What changed

Menu bar apps are asked to quit too, except the system's own, and Storage Map shows the sheet.

### What catches it now

`Tests/TidyCoreTests/QuitAppsTests.swift`: `testMenuBarAppsAreAskedToQuitButNotTheSystemOnes` covers which apps are
asked. No test covers the sheets themselves.

## 2026-12-05: Build folders still in use were preselected

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

Build folders were preselected by date alone, and a stray build file in the home folder made all of it a project.

### What could be lost

The virtual environment of a running service, folders committed to Git, all of `~/.gradle` with its signing keys. All
went to the Trash.

### What changed

Build folders that a process works in, that a launch agent names or that Git tracks wait for review, as do those that
could not be checked. This is checked again right before removal. Nothing directly in the home folder is a build folder.

### What catches it now

`Tests/TidyCoreTests/UserCacheSafetyTests.swift`: `testBuildFoldersInUseAreNotPreselected` and
`testBuildFoldersAreCheckedAgainBeforeRemoval`.

## 2026-12-05: Developer caches still in use were preselected

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

Yarn's global cache, Cargo's Git checkouts, Hugging Face's chunk cache, every Xcode device support folder and the
caches of an open VS Code or Xcode were preselected.

### What could be lost

Dependencies that builds and Yarn Plug'n'Play projects read directly, and device support files that take long to copy
again. All went to the Trash.

### What changed

None of those are preselected. Open VS Code and Xcode keep their caches, checked again at removal. Simulator runtimes
must be ready and alone under their identifier.

### What catches it now

`Tests/TidyCoreTests/UserCacheSafetyTests.swift`: `testDeveloperCachesThatBuildsReadAreNotPreselected`,
`testXcodeKeepsTheLatestDeviceSupportAndWaitsForXcode` and
`testOnlyReadySimulatorRuntimesAloneUnderTheirIdentifierAreOffered`.

## 2026-12-05: Almost every cache was preselected, even under open apps

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

User Cache Files preselected every folder of `~/Library/Caches` but 12. Full Scan and automations took that selection.
Nothing checked whether the app that owns a cache was open, at the scan or at removal.

### What could be lost

Tools and models kept in folders called caches (the JDK installed by Coursier, PDM's packages, test browsers, local
models), which have to be installed or downloaded again, and project environments that link to them would break.
Emptying the account and identity caches brings up login keychain prompts. A running app can misbehave when its cache
leaves under it.

### What changed

`CacheSafety` never offers sync, account, password manager, system interface and security agent caches, nor Coursier's
and PDM's folders. Browser, tool and model caches are offered but not preselected. The cache of an open app, or any
cache when the running processes cannot be read, is not preselected. `Executor` checks again right before moving
anything out of `~/Library/Caches`. The AI tool caches kept in `~/Library/Application Support` wait for their app the
same way. The Uninstaller, App Leftovers and Space Lens may still remove what the scans never
offer, since the user picks it, but not while its app is open.

### What catches it now

`Tests/TidyCoreTests/UserCacheSafetyTests.swift`: `testDangerousCachesAreNeverOffered`,
`testToolAndBrowserCachesAreNeverPreselected`, `testCacheOfARunningAppIsNotPreselected`,
`testUnknownProcessListPreselectsNothing`, `testExecutorRefusesACacheThatMustStay` and
`testAIToolCachesInApplicationSupportWaitForTheirApp`.

## 2026-12-04: Automations could delete for good with nobody watching

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

An Automations rule set to clean automatically emptied the Trash, the user's and that of connected drives, with nobody
at the screen. A rule that asked first scanned again when Clean was clicked, so what had reached the Trash after the
notification was deleted too. Every file in Mail Downloads was preselected, so automations and Full Scan moved them to
the Trash, and a rule that also emptied the Trash could later delete them.

### What could be lost

Files in a Trash that the user still meant to put back. An attachment edited and saved from Mail, which may have had no
other copy.

### What changed

A rule that includes a category in `CleanupEngine.permanent`, or that finds anything to delete for good, only asks.
Clean removes what the notification announced, the same files and not others that took their names, and asks again when TidyMac no longer remembers it. Rules saved in
automatic mode with Trash Bins now ask. Mail Attachments is no longer offered to automations or preselected anywhere.

### What catches it now

`Tests/TidyCoreTests/AutomationSafetyTests.swift`: `testARuleNeverDeletesForGoodByItself`,
`testCleanOnlyRemovesWhatWasAnnounced`,
`testAnotherFileAtAnAnnouncedPathStays`, `testSavedRulesAreBroughtInLine` and
`testMailAttachmentsAreNeverPreselectedNorUnattended`.

## 2026-12-04: Removing a Time Machine snapshot reached every mounted disk

Found in an internal review, no report. **Affected:** 1.0.0-rc.1 and 1.0.0-rc.2.

### What happened

TidyMac listed the startup disk's snapshots with `tmutil listlocalsnapshots /` and removed each one with
`tmutil deletelocalsnapshots <date>`. Its manual says the date form deletes that date's snapshots "on all mounted
disks", so a snapshot on another disk could go too, although TidyMac never showed it. The newest snapshot and those
kept from a backup were offered like any other, and nothing stopped a removal during a backup.

The "Thin Time Machine Snapshots" maintenance task ran `tmutil thinlocalsnapshots / 999999999999 4`, which asks
macOS to remove every snapshot of the startup disk it can.

### What could be lost

Local snapshots, so the ability to put back from them a file changed or deleted since the last backup. Files on the
disks and backups on a backup disk were not touched.

### What changed

`LocalSnapshotReader` lists the Data volume with `diskutil apfs listSnapshots -plist` and deletes one snapshot at a
time by its APFS UUID. It never offers the newest (by transaction number), a `.backup` one, a mounted one or one macOS
does not mark purgeable. Right before each deletion it reads the list again and refuses while Time Machine is backing
up or its state cannot be read. The thinning task is gone, and automations never delete a snapshot.

### What catches it now

`Tests/TidyCoreTests/LocalSnapshotsTests.swift`: `testRemoveDeletesExactlyOneSnapshotByUUIDOnTheDataVolume` pins the
command, `testRemoveRunsNothingForWhatMustStay` covers the checks made before it, and `testNoOtherCodeDeletesSnapshots`
fails if `tmutil`'s deletion verbs come back or `diskutil`'s appears anywhere else.
