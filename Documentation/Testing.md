# Testing Sanguine

Initial validation: Xcode 27.0, iPhone 17 Pro Max simulator running iOS 26.5. All 28 unit tests and 2 UI tests passed. The simulator app was built with signing enabled so its simulated HealthKit entitlement was included. The [home-screen screenshot](Screenshots/Home.png) comes from that UI test run. Real BLE reception and a final Health save on the physical iPhone remain unverified.

## Automated checks

The reliability regression suite includes `HealthStoreIntegrationTests`. With blood pressure write authorization already enabled, this simulator-only test performs five actual Health-store round trips, verifies both quantity records and their correlation, repeats native saves and app retries, confirms a single correlation remains, and removes its synthetic data. On an unconfigured simulator it explicitly skips rather than treating mocked saves as integration coverage. No synthetic writes run on a physical iPhone.

The installed iOS 26.5 simulator has a [documented permission-dialog regression](https://developer.apple.com/forums/thread/825866); for this test, enable Blood Pressure under Settings → Privacy & Security → Health → the test app. This simulator issue is separate from the reported iOS 27.2 phone, where write permission was already enabled.

The November 17 UX update passed 39 unit tests and 2 UI tests on the same simulator. Added coverage checks reconnect-loop cancellation, saved-cuff restoration and forgetting, selective bulk removal, and preserving newly arriving readings and existing Health saves during removal. Periodic reconnection with a physical cuff still needs device verification.

The shared Sanguine scheme runs unit tests for BLE packets, IEEE 11073 SFLOATs, kPa conversion, optional fields, incomplete packets, dates, atomic storage failures, replay suppression, partial Health saves, and Health correlation construction. UI tests cover first launch, the privacy screen, pairing help, and pulse preference persistence.

With Xcode selected, run:

```sh
xcodebuild -project Sanguine.xcodeproj -scheme Sanguine \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' test
```

Choose an installed simulator name if that device is unavailable. Health sample tests construct native HealthKit objects; the import coordinator uses a test writer. They do not validate a production Health database or a physical Bluetooth link.

## First on-device test

1. Open Sanguine.xcodeproj in Xcode. Choose your Apple development team for the app and test targets, and a unique bundle identifier if necessary. Keep the HealthKit capability enabled. Select your connected iPhone and run Sanguine.
2. Tap Enable Apple Health and allow systolic and diastolic writes. Leave Also save pulse off for the first test. No Health read access should be requested.
3. Tap Connect a cuff and allow Bluetooth. Hold the cuff's START button until Pr appears, then release. Select the UA-651BLE. Accept the system pairing prompt if it appears. The cuff should display End, and Sanguine should show Ready for a reading.
4. Follow the cuff manual to take a reading, using its physical START button. Keep Sanguine open. Compare systolic, diastolic, pulse, and timestamp with the cuff and iPhone. Verify the displayed Health save status.
5. In Apple Health, open Heart → Blood Pressure → Show All Data. Confirm the two pressure values are paired as one reading, have the correct time, and show Sanguine as the source.
6. Enable Also save pulse, grant Heart Rate write access, and verify pulse from a subsequent ordinary reading appears under Heart Rate. Sanguine should not request read permissions.

## Follow-up hardware checks

- Let the cuff sleep, then wake it and reconnect. Confirm subsequent readings arrive.
- After receiving a reading, if the cuff closes its BLE link while its display remains on, Sanguine should quietly show Waiting for next reading and keep one reconnect request pending, without a spinner or retry/repair flow. A subsequent ordinary measurement should arrive without tapping Reconnect. Check Connection details for whether iOS handled auto-reconnection or Sanguine queued the fallback request. Explicit Disconnect and backgrounding must still stop this waiting connection.
- Leave the home screen open with a saved cuff. Sanguine should try reconnecting immediately and every 30 seconds while idle. Opening Settings or pairing help pauses new attempts. Tapping Disconnect pauses automatic attempts until the next home visit or a manual reconnect. Verify that existing scans and connections are never interrupted by a retry.
- Take an ordinary reading with Sanguine closed, then reopen and reconnect. Check whether the cuff sends the stored record, and confirm its original time. Do not assume historical replay works until tested on this unit.
- Reconnect again and check that the same timestamped record does not produce a second Health entry.
- Deny blood pressure writes. A received reading should wait locally and survive an app restart. Enable access in Apple Health and retry; it should save once.
- For the latest reading, tap Check and retry Health save. A verified existing record should remain a single Health entry. If Health does not return the record, the reading must remain in Waiting to save with an error instead of showing Saved to Apple Health. Confirm the new containing-record device assignment produces a visible paired entry on the physical iPhone.
- With multiple waiting readings, tap Select, choose a subset, and remove it. Confirm unselected readings remain. Use Select all to clear the section, and verify the confirmation does not remove anything already in Apple Health. New readings arriving after the confirmation opens must remain outside that removal.
- On a fresh installation, Settings must not show a cuff or Forget cuff. After pairing it should show the cuff's actual Bluetooth name. Forget cuff must hide that section immediately and keep it hidden after relaunch.
- With several waiting readings, tap Select, choose a subset or Select all, and confirm Remove selected. Only that selection should disappear. Canceling should keep the queue. Existing Health samples must remain, and later cuff replay of removed timestamped entries must not re-add them.
- With pulse enabled, deny only Heart Rate writes. Blood pressure should save, with pulse waiting. Retry after granting access. Blood pressure should not be written again.
- Turn off Bluetooth or decline Bluetooth permission and check the connection message. Restore access and scan again.
- Background the app during a connection. Collection should stop; reconnect after returning. No background operation is promised.
- Check a reading immediately after the first pairing and after battery replacement to validate cuff clock synchronization. Hardware revisions may differ.

Use Settings → Connection details to inspect in-memory service discovery and subscription events. These events do not include measurement values. Record whether pairing reached End, whether Sanguine reached Ready, and which step failed when reporting a hardware problem.

The user has confirmed direct cuff pairing, reading reception and Apple Health saving on their iPhone. The new system accessory setup and two-phone pairing repair below still require physical testing.


## Pairing recovery checks (November 20)

Validation: the physical-iPhone build succeeded. The simulator suite passed 70 unit tests and 2 UI tests; the existing real Health-store integration test skipped because this simulator lacks blood pressure write authorization. It did not count a mocked save as native Health coverage.

Automated coverage uses an injected setup adapter to verify activation/migration ordering, picker cancellation, failed/successful removal, retained recovery steps after relaunch, external authorization removal, manual Settings removal and setup-session restart, and discovery keys in the built app. Journal and coordinator tests cover ownership holds across Health access and retries, explicit approval of one reading, persistence failures, completed-record deduplication, and resumption with late-history protection. These tests do not operate an actual system accessory picker or delete a physical bond.

On two physical iPhones with the purchased UA-651BLE:

1. Update the first phone. With a previously saved cuff, tap Confirm cuff setup and complete the one-time iOS migration before reconnecting. Cancelling must leave the remembered cuff intact and offer another attempt. Failed system setup must offer Restart iPhone setup; it must not offer an unrestricted Bluetooth scan on iOS 18+.
2. Confirm an ordinary new measurement still arrives and saves. A sleeping cuff or ordinary timeout must not create the replaced-pairing warning.
3. Close Sanguine on the first phone, pair the cuff to the second phone and take a measurement. Return to the first phone and reconnect. Record the actual CoreBluetooth error in Connection details. If the cuff reports removed pairing information, repair should open automatically. If only a generic failure appears, use Pairing help → Repair a replaced pairing and confirm.
4. In repair, cancel Remove old pairing at the iOS prompt. The flow must stay at removal, not claim success, and retain the saved device after relaunch. Then complete removal and verify the old pairing disappears from Bluetooth Settings. iOS owns any confirmation prompt.
5. Put the cuff in Pr mode and tap Connect cuff. Check that it appears in the system picker. If migration, removal or advertising matching fails, use the displayed Bluetooth Settings steps for removal and retry the system picker for discovery. iOS 17 uses the original scan instead. Report the failing step if the system picker cannot discover the cuff; enabling ASK restricts scans, so unrestricted scanning would need a separate build without the ASK declaration.
6. After successful re-pairing, keep the app open until the cuff finishes sending its history. Every unseen reading must stay in Waiting to save, including any fresh reading taken before finishing review. Check Health to confirm it hasn't been imported. Retry waiting readings and changing Health access must not import held items.
7. Tap a held reading. Confirm only your own reading with Yes, save to my Apple Health, checking its measured time; remove other people's readings (bulk removal is available). Finish review must remain disabled until no ownership reviews remain and the pairing is repaired.
8. Tap Finish review and resume automatic saving. A fresh subsequent measurement should save automatically. A replayed historical or undated reading should require review. Repeat the two-phone handoff, and test a relaunch both before removal and between removal and re-pairing.

Initial cuff reception and Health saving were confirmed by the user before this change. The new AccessorySetupKit migration/removal and two-phone recovery sequence still require the above hardware test.


## Accessory setup activation crash correction

The first physical deployment reported ASErrorDomain code 100 and terminated because NSAccessorySetupBluetoothCompanyIdentifiers was present as an empty array. Remove that unused key; discovery uses service 1810 and the UA-651BLE name. The simulator's setup mock did not expose this framework validation, and the old built-plist test checked presence instead of valid contents.

Check configuration before constructing ASAccessorySession, including on retry, and report an ordinary setup error for empty or malformed declared arrays. Regression tests cover the exact empty-company-array input, missing required identifiers, and failure reporting without initializing the native session. The built-app test checks the unused key is absent and required filters are valid.

Validation: 75 unit tests passed; the existing Health-store integration test skipped because simulator write permission is unavailable. The iPhone build succeeded, and its generated Info.plist has no company-identifier key and retains the nonempty service/name declarations. The user has since confirmed successful launch on the physical iPhone. The multi-device cuff pairing sequence still needs physical testing; simulator tests don't establish that result.


## Privacy language review

Checked the home screen, Settings, pairing and recovery guidance, review/removal dialogs, permission text, privacy manifest and README against the storage and Health-writing code. Copy now explains on-device review storage (including other people's cuff readings), no automatic expiry, retention until all requested saves finish or removal, retained identifiers/preferences/recovery state, and the latest reading remaining in memory after queue removal. It distinguishes local queue removal from Apple Health records and cuff memory, and explains verification of Sanguine's own Health writes without read permission.

The existing two UI tests passed with the updated privacy labels, and the final simulator build succeeded. The README screenshot was refreshed from that UI run. This change updates communication only; storage, review gates, permissions and Bluetooth behavior are unchanged.


## Picker handoff and recovery reconnect regressions (November 23)

Physical testing exposed a lost selection when the first accessoryAdded event wasn't authorized yet. A later authorization snapshot updated the list without starting the measurement connection. Persisted recovery state then blocked home reconnection and reopened repair after relaunch. An early button press could also be dropped before session activation, and a missing picker event left the entire cuff card disabled.

Regression coverage now feeds the adapter's value-based selection reducer with delayed authorization before/after dismissal, migration and snapshot-only selection, multiple cuffs, duplicate events, cancellation and superseded requests. Lifecycle tests check queued early actions, exact-ID choices after cancellation, approved recovery targets after relaunch, presentation/activation timeouts, visible-picker cancellation, removal completion after cancellation, background handoff and protected ownership review for replacement UUIDs. System setup diagnostics remain in memory and contain no blood pressure or pulse values.

Physical retest:

1. Install this update over the existing app so the current waiting readings and recovery state remain available.
2. Keep Sanguine open on Home and wake the cuff. If the remembered cuff is already authorized by iOS and removal was previously confirmed, Sanguine should attempt the measurement connection without another pairing prompt. Watch Starting Bluetooth → Connecting → Preparing cuff → Ready for a reading.
3. If the app still offers Finish cuff connection, open it. If the cuff appears among accessories already set up with iOS, tap Connect beside its actual name/identifier. This finishes the connection without restarting pairing. Use Set up a cuff with iPhone only if another system setup is needed.
4. Cancel setup or let a missing prompt time out. Controls must become available without force quitting. Retry immediately; callbacks from the prior session must not reopen or alter the new operation. A visible picker may remain open while pairing; Cancel cuff setup is also available after returning to Sanguine.
5. Complete pairing, including returning from the background while the recovery sheet is open. Sanguine must finish the live measurement connection before declaring repair complete. Confirm new readings remain held for the one-time ownership review and save only those that are yours.
6. Repeat the two-phone handoff. If a step still fails, copy the last entries in Settings → Cuff → Connection details; these now include system-picker events, authorization states and the transport handoff.

Validation: 103 unit tests and 2 UI tests passed, with the existing Health-store integration test skipped because simulator write permission is unavailable. The physical-iPhone build succeeded. A normal reconnect of an accessory already approved by iOS doesn't require a new system picker. Simulator tests and an iPhone build cannot establish physical cuff behavior; this updated handoff still requires the above retest.

For command-line checks, override SYMROOT and OBJROOT as well as derivedDataPath when Xcode has a shared custom build location. Otherwise separate simulator/device builds can contend for the same build database.


## Reading review and quiet cuff waits (November 24)

The user confirmed the previous pairing-handoff fix works. New changes make the latest reading's ownership/date review label an actual button opening its pending review sheet, and make the ownership approval a prominent checkmarked Yes, save to my Apple Health button. Existing removal, review and Health permission semantics remain in place.

Availability tests cover accessory-scoped poweredOff/unauthorized states, clearing stale errors on poweredOn, and preserving confirmed pairing repair. Listening tests cover disconnect after successful readiness, valid versus malformed packets, suppression of home retries while waiting, Stop listening/background cancellation, and pairing-error precedence. A valid cuff packet is receipt only; Health save status remains separate.

Physical/UI retest:

- With Bluetooth on, Sanguine must not infer the phone's radio is off from an accessory-scoped unavailability state. Check recovery when availability returns.
- Tap Review whose reading this is on the latest reading. Its waiting-reading sheet must open. Check the time, then use the prominent Yes button only for your own reading; removal remains a separate destructive choice.
- After a successful cuff transfer and normal disconnect, expect Waiting for next reading, no spinner, and a Stop listening button. Take another measurement with Sanguine open; it should arrive through the one pending native connection without pressing Reconnect. The app's periodic retry task should not run during this wait.
- Stop listening, backgrounding, or forgetting the cuff must cancel the wait. A genuine removed-pairing error must still enter guided repair, with unreviewed readings protected.

Validation: 117 unit tests and 2 UI tests passed; the existing native Health-store integration test skipped because simulator write permission is unavailable. The iPhone build succeeded.

Quiet listening stays foreground-only. The implementation avoids repeated scans/connection requests, but simulator tests cannot measure physical Bluetooth battery use or confirm the next advertising window on the cuff; those remain device checks.
