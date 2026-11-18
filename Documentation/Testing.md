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
- After receiving a reading, if the cuff closes its BLE link while its display remains on, Sanguine should show Waiting for cuff and keep a reconnect request pending. A subsequent ordinary measurement should arrive without tapping Reconnect. Check Connection details for whether iOS handled auto-reconnection or Sanguine queued the fallback request. Explicit Disconnect and backgrounding must still stop this waiting connection.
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

The user has confirmed initial cuff pairing and reading reception. The new connection recovery and Health save fix still require a physical iPhone/cuff retest; simulator Health-store success does not establish physical BLE behavior or iOS 27.2 behavior.
