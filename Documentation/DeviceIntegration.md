# Device integration

## Sources

- [A&D UA-651BLE instruction manual](https://medical.andonline.com/wp-content/uploads/2022/08/UA-651BLE-Manual-1WMPD4004526C.pdf), pairing and stored data sections.
- [Bluetooth Blood Pressure Service](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/BLS_v1.1.1/out/en/index-en.html).
- [Published UA-651BLE GATT discovery](https://github.com/HEADS-project/ThingML-BLE/blob/master/Documentation/AND_Medical_UA651BLE.md). This is a developer's observation of hardware, not a guarantee for every revision.
- [Apple Health authorization](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data).
- [Saving Health data](https://developer.apple.com/documentation/healthkit/saving-data-to-healthkit).
- [Health sync identifiers](https://developer.apple.com/documentation/healthkit/hkmetadatakeysyncidentifier).

## Bluetooth contract

| UUID | Purpose |
| --- | --- |
| 1810 | Blood Pressure Service |
| 2A35 | Completed measurement indications |
| 2A49 | Feature flags, read if exposed |
| 2A08 | Writable Date Time in the published UA-651BLE Blood Pressure Service |
| 180F / 2A19 | Optional battery percentage |
| 180A / 2A24 | Optional model number |

Only subscribe to the standard completed-measurement characteristic. No proprietary commands or attempts to start cuff inflation. Set the documented Date Time characteristic only when the actual peripheral exposes write support. A successful write confirms Bluetooth acceptance, not hardware clock accuracy; compare a real measurement against the iPhone during testing.

Connections enable iOS 17's `CBConnectPeripheralOptionEnableAutoReconnect`. A remote disconnect keeps the selected peripheral and iOS reconnect request alive, with no app-imposed wait timeout. If iOS does not report an automatic reconnect, issue a pending reconnect request immediately. Re-discover services and re-subscribe after each connection. Only initial connection and service preparation have 30-second deadlines. Explicit Disconnect, Forget, and backgrounding cancel the session. The app cannot force a cuff that ends its own BLE link to keep its radio connected; the pending request is intended to catch its next advertising window. Connection details distinguish a clean remote close from an error domain/code without recording health values.

Decode each optional field by its flag and reject truncated, unsupported, or unavailable mandatory values. Convert kPa to mmHg before Health saving. Cuff timestamps have no timezone; interpret them in the iPhone's current timezone. Travel and daylight-saving changes can make old cuff times ambiguous. Let the user review unsaved times and require confirmation for missing, invalid, pre-2000, or future times.

The manufacturer describes up to 30 temporarily stored records and automatic transfer on a later successful connection. Historical replay behavior, clock behavior, and current production unit pairing must be tested with the physical device.

## Pairing repair and shared use

The UA-651BLE retains one paired receiver; pairing with another phone replaces the previous pairing (A&D manual, pairing section). This is distinct from an ordinary sleeping cuff or radio timeout. On a saved UA-651BLE, an actual `CBError.peerRemovedPairingInformation`, including a wrapped underlying error, pauses reconnection and opens repair guidance. Other errors keep the normal connection behavior. An explicit Repair a replaced pairing action in Pairing help covers cases where iOS reports only a generic failure; it doesn't claim the cuff reported a specific error.

On physical iPhones running iOS 18+, use [AccessorySetupKit discovery and migration](https://developer.apple.com/documentation/accessorysetupkit/discovering-and-configuring-accessories) and [system accessory removal](https://developer.apple.com/documentation/accessorysetupkit/asaccessorysession/removeaccessory(_:completionhandler:)). Activate the session before creating CoreBluetooth. A saved UUID absent from the authorized list needs a one-time `ASMigrationDisplayItem` confirmation; do not initialize `CBCentralManager` before that migration. New setup matches advertised Blood Pressure Service 1810 plus the UA-651BLE name substring. The used service and name identifiers are declared in Info.plist. The unused company-identifier key is omitted: declaring an empty array causes AccessorySetupKit to terminate the app during activation (observed on the user's iPhone). Configuration is checked before constructing ASAccessorySession so empty or missing declarations produce a setup error instead of entering that fatal initializer.

Cache the selected UUID even when the initial accessoryAdded event is awaiting authorization. Connect only after both picker dismissal and authorization, accepting later accessoryChanged/migrationComplete snapshots. An explicit selection takes priority over unrelated newly authorized devices; never choose arbitrarily among multiple targets. Keep a bounded authorization wait after dismissal even if the added event was absent. Ignore callbacks from replaced native sessions and completed picker requests, and dispatch completion errors onto the main actor. Transient authorization snapshots don't delete the saved cuff; explicit removal/unauthorized events revoke access. A migrated stale bond does not count as repaired. Removal must succeed, or the user must explicitly confirm forgetting the cuff in Bluetooth Settings, before fresh setup is allowed. A cancelled/failed system removal keeps the recovery step and saved identity. Only a successful measurement subscription clears the pairing issue. Once old pairing removal is confirmed, an already authorized remembered UUID can finish a normal Bluetooth reconnect, including after relaunch, without another picker. A different authorized UUID must be selected explicitly from the recovery screen. Register it in the protected review journal before any transport request. Pending explicit reconnect/setup requests resume after session activation; a handoff received in background resumes when the app returns to foreground. A second confirmed loss requires removal again. Removing authorization outside Sanguine stops the connection and clears the app preference without claiming another phone caused it.

AccessorySetupKit does not run in Simulator. iOS 17 retains the existing CoreBluetooth scan with guided Settings → Bluetooth → Forget This Device steps. On physical iOS 18+, Settings is a fallback for removing the old bond; subsequent discovery must still use the system picker. Apple explains in [Meet AccessorySetupKit](https://developer.apple.com/videos/play/wwdc2024/10203/) that declaring support restricts CoreBluetooth scans to accessories approved through that picker, so the app does not offer an unrestricted scan fallback on those systems. A failed or invalidated session can be restarted without initializing Bluetooth ahead of migration. If the hardware cannot be discovered by the system picker, a future build would need to remove the ASK declaration and use only guided CoreBluetooth repair. Advertising compatibility and OS removal require physical testing on the purchased cuff. There is no silent scheduled unpairing and no sharing-mode setting. Session activation and missing picker presentation have separate 15-second bounds; a visible picker isn't expired by the presentation timer. Cancel remains accessible during setup, invalidates the native session, and preserves reading review. Native failures/timeouts also isolate the old session before retry so late raw events can't affect the next request. A cancelled removal's eventual completion cannot advance repair. Connection details include transient setup-event/state counts without measurement values.

Before any subsequent connection, persist an ownership review gate in the protected import journal. Every unseen reading received during recovery is held, including a fresh reading, because the standard packet doesn't identify stored versus live data or its owner. Record replacement peripheral UUIDs before connecting. Health access prompts, retry saves, relaunches and app-level Forget cannot bypass this gate. Existing fingerprints continue suppressing previously handled packets for the same UUID; a changed UUID may require the user to recognize a previously imported reading during review.

The user must explicitly save a held reading to their own Apple Health (confirming its time) or remove it. Once repair succeeds and all held readings have been reviewed or removed, Finish review and resume automatic saving ends this one-time gate. Older, undated, or future-dated packets from an affected UUID still require ownership review afterward. Keep the app open until the cuff finishes sending history before finishing review. Pending values remain protected on disk; after import or removal the stored queue retains identifiers and recovery state. The latest reading can still be displayed from memory, as described below.

## Health contract

Request write access to bloodPressureSystolic and bloodPressureDiastolic, with heartRate only when pulse saving is enabled. Read access is an empty set. Store blood pressure as a correlation containing the two quantities, with pulse as a separate sample. Use stable per-component sync identifiers and sync version 1, including on the two correlation children.

Attach the same cuff `HKDevice` to the correlation and both contained quantities. Real-store testing reproduced accepted-but-missing writes when only the quantities carried the device, and confirmed stored records when the containing correlation also carried it. Sample construction tests alone did not expose this failure.

Before writing, check whether this app already has the matching stored reading. After a write, verify the correlation, its timestamp and values, and both actual quantity records by their UUIDs. Verification predicates explicitly restrict results to Sanguine's own source; no Health read authorization is requested. Allow short visibility retries and one bounded write retry with the same sync identifiers. An unverified save throws and leaves the values in the protected local queue. Do the equivalent verification for optional pulse.

Save blood pressure before optional pulse. Persist progress after each confirmed save. Pulse permission denial must not prevent blood pressure transfer. A crash between a Health save and a local acknowledgement retries with the same Health sync identifier. Health handles matching identifiers and versions without creating a new imported reading.

The latest in-memory reading has a Check and retry Health save action. This explicitly requeues its values on disk before retrying and verifies existing records before writing again. It does not create a permanent reading history or recover values already removed before an app restart.

## Local data

Keep pending readings in an atomic, complete-file-protected Application Support journal excluded from backup. Save the journal before attempting Health transfer. Readings awaiting ownership/date review or Health transfer have no automatic expiry: they stay in the queue until all requested saves complete or the user removes them. After a reading leaves the queue, its numeric values are removed from that queue and its identifier remains to help suppress cuff replay. Cuff preferences and recovery state also persist locally. Do not overwrite an unreadable journal with a fresh empty queue.

With a usable device timestamp, the fingerprint hashes peripheral UUID and raw packet. Without a usable timestamp, assign an independent identifier and require date confirmation: equal pressure values alone cannot safely distinguish a replay from a new measurement. Reinstalling the app removes this local replay history. The app cannot identify readings imported by another app.

The latest reading remains in AppModel memory for display and explicit retry until replaced or the app process restarts, even after its queue entry is completed or removed. Removing a waiting entry doesn't clear this in-memory display, delete Health samples, or clear the cuff's memory. File protection and backup exclusion apply to the reading queue; don't imply that every preference or OS-managed Health record is excluded from backups.

Privacy communication should describe local receipt and storage separately from off-device collection. The app makes no uploads or analytics requests. Its empty collected-data declaration reflects on-device processing; Apple describes [data processed only on device](https://developer.apple.com/app-store/app-privacy-details/) as outside App Store data collection. Health's sharing, iCloud sync and backups remain under the user's iOS settings. No Health read authorization is requested, but own-source queries verify records written by Sanguine.

No background mode is declared. Keep Sanguine open during synchronization. Do not promise that every LCD warning is transmitted; the manufacturer describes the irregular heartbeat indicator as LCD only on some revisions.
