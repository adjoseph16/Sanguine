# Sanguine

A small, private iPhone bridge from an A&D Medical UA-651BLE blood pressure cuff to Apple Health. Native SwiftUI, CoreBluetooth, and HealthKit; no third-party dependencies.

![Sanguine home screen](Documentation/Screenshots/Home.png)

## First milestone

Pair directly with the cuff, receive completed readings with Sanguine open, and write paired systolic/diastolic measurements plus optional pulse to Apple Health. No manufacturer's app or account is required by this app. Direct communication with the user's particular cuff still requires physical verification.

Health is the permanent reading history. Sanguine keeps unsaved readings in a protected local retry queue and removes their values after successful transfer. Small import fingerprints prevent replayed cuff records from being imported repeatedly. No Health read permission is requested.

## Development

Open `Sanguine.xcodeproj` with Xcode 16 or newer. The app targets iPhone, iOS 17 or newer. Select your Apple development team and a unique bundle identifier under Signing & Capabilities before installing on a phone. HealthKit must be available to the signing team and provisioning profile.

The Xcode scheme includes unit and UI tests. Bluetooth cuff testing requires a physical iPhone; the simulator cannot validate a real BLE connection. See [Testing](Documentation/Testing.md) for build commands and the first on-device test, and [Device integration](Documentation/DeviceIntegration.md) for protocol and data-handling decisions.

## Scope

Foreground sync only. Measurements start using the cuff's physical START button. No remote inflation control, manufacturer cloud connection, clinical classification, manual measurement entry, or duplicated long-term history.
