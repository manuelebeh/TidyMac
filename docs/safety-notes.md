# Safety notes

Every time TidyMac removed, or could have removed, something it should not have. Each entry names the test that would
catch it again. A lesson that is only written down is not done.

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
