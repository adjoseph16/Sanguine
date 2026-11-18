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

## Health contract

Request write access to bloodPressureSystolic and bloodPressureDiastolic, with heartRate only when pulse saving is enabled. Read access is an empty set. Store blood pressure as a correlation containing the two quantities, with pulse as a separate sample. Use stable per-component sync identifiers and sync version 1, including on the two correlation children.

Attach the same cuff `HKDevice` to the correlation and both contained quantities. Real-store testing reproduced accepted-but-missing writes when only the quantities carried the device, and confirmed stored records when the containing correlation also carried it. Sample construction tests alone did not expose this failure.

Before writing, check whether this app already has the matching stored reading. After a write, verify the correlation, its timestamp and values, and both actual quantity records by their UUIDs. Verification predicates explicitly restrict results to Sanguine's own source; no Health read authorization is requested. Allow short visibility retries and one bounded write retry with the same sync identifiers. An unverified save throws and leaves the values in the protected local queue. Do the equivalent verification for optional pulse.

Save blood pressure before optional pulse. Persist progress after each confirmed save. Pulse permission denial must not prevent blood pressure transfer. A crash between a Health save and a local acknowledgement retries with the same Health sync identifier. Health handles matching identifiers and versions without creating a new imported reading.

The latest in-memory reading has a Check and retry Health save action. This explicitly requeues its values on disk before retrying and verifies existing records before writing again. It does not create a permanent reading history or recover values already removed before an app restart.

## Local data

Keep pending readings in an atomic, complete-file-protected Application Support journal excluded from backup. Save the journal before attempting Health transfer. Completed readings leave only a fingerprint to suppress cuff replay; their numeric values are removed. Do not overwrite an unreadable journal with a fresh empty queue.

With a usable device timestamp, the fingerprint hashes peripheral UUID and raw packet. Without a usable timestamp, assign an independent identifier and require date confirmation: equal pressure values alone cannot safely distinguish a replay from a new measurement. Reinstalling the app removes this local replay history. The app cannot identify readings imported by another app.

No background mode is declared. Keep Sanguine open during synchronization. Do not promise that every LCD warning is transmitted; the manufacturer describes the irregular heartbeat indicator as LCD only on some revisions.
