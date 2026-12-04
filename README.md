# Sanguine

### A privacy-first blood pressure logger

This app aims to allow people to easily and privately track their blood pressure in Apple Health without ads and without needing to worry about handing their data over to a third-party company. The data lives only on the blood pressure cuff, in Apple Health, and only transitionally in this application until writing to out to Apple Health and deleting. This app will always be fully open source, fully ad-free, and will never sell your data.

I built this for myself, but I figure other people might want to use it as well. Currently, only one cuff is supported, but I'd be happy to test out and integrate others if I can have temporary access to them.

##### Disclaimer

This app is built and maintained by AI - however, there is no AI within the product. No AI will ever have access to your data. The code is here for you to verify: Please feel free to vet my claims yourself.

---

A small, private iPhone bridge from an A&D Medical UA-651BLE blood pressure cuff to Apple Health. Native SwiftUI, CoreBluetooth, AccessorySetupKit, and HealthKit; no third-party dependencies.

![Sanguine home screen](Documentation/Screenshots/Home.png)

## First milestone

Pair directly with the cuff, receive completed readings with Sanguine open, and write paired systolic/diastolic measurements plus optional pulse to Apple Health. No manufacturer's app or account is required by this app. The user has verified direct reception and Apple Health saving with their purchased cuff.

Apple Health holds your saved history. Sanguine stores readings awaiting review or transfer in a file-protected queue on this iPhone, excluded from backups. They remain until all requested Health saves finish or you remove them; there is no automatic expiry. After pairing repair, the queue may contain someone else's cuff readings, so unseen readings wait for explicit ownership review before any Health save.

Once a reading leaves the queue, its stored values are removed. Identifiers that help prevent duplicate imports, cuff preferences and recovery status remain locally. The latest reading stays in memory for display until another arrives or Sanguine restarts, even after saving or removal. Removing a waiting reading doesn't delete Apple Health records or clear the cuff's memory.

Sanguine doesn't upload readings to its developer or the cuff manufacturer and requests no Health read permission. It checks only its own saved Health records to confirm transfer. Apple Health sharing, iCloud sync and backups follow your iOS settings.

## Development

Open `Sanguine.xcodeproj` with Xcode 16 or newer. The app targets iPhone, iOS 17 or newer. Select your Apple development team and a unique bundle identifier under Signing & Capabilities before installing on a phone. HealthKit must be available to the signing team and provisioning profile.

The Xcode scheme includes unit and UI tests. Bluetooth cuff testing requires a physical iPhone; the simulator cannot validate a real BLE connection. See [Testing](Documentation/Testing.md) for build commands and the first on-device test, and [Device integration](Documentation/DeviceIntegration.md) for protocol and data-handling decisions.

## Reconnecting after another phone uses the cuff

The UA-651BLE remembers one paired phone. On a confirmed replaced pairing, Sanguine guides removal and re-pairing, then holds new readings for a one-time ownership review. Supported iPhones use iOS accessory setup; Bluetooth Settings instructions are available if in-app pairing removal fails. iOS 17 keeps the original Bluetooth scan. Existing cuffs need a one-time setup confirmation on iOS 18+. This new system pairing flow requires a physical two-phone test; see [Testing](Documentation/Testing.md#pairing-recovery-checks-november-20).

## Scope

Foreground sync only. Measurements start using the cuff's physical START button. No remote inflation control, manufacturer cloud connection, clinical classification, or manual measurement entry. Saved history lives in Apple Health; Sanguine holds readings awaiting review or transfer and the latest reading for display during the current session.

## Support
Submit issues here with GitHub: Use the Issues bar up top, or click [this link](https://github.com/adjoseph16/Sanguine/issues/new) to submit a new issue directly.
