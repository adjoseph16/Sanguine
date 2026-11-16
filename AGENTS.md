# Working on Sanguine

- Ask the user to clarify ambiguous requests; do not guess product requirements.
- Keep this project separate from LiftLog.
- Commit each distinct change separately. Do not leave completed work uncommitted.
- Keep runtime data on the device and in Apple Health. No accounts, servers, analytics, ads, network clients, or third-party SDKs.
- Request write access only to the Health types needed for blood pressure and optional pulse; request no Health read access.
- Do not silently lose pending readings or report Health saves before they succeed.
- Foreground synchronization is the first milestone; do not promise unattended background collection.
- Test BLE decoding, persistence, duplicate prevention, and Health sample construction when changing those paths.
- State clearly which behavior still requires physical cuff testing.
