# Sanguine 1.0 App Store assets

Use the English (U.S.) localization in App Store Connect.

1. Under **Header and Search Results → Header**, upload `Header-and-Search.png` as the 5244 × 2950 universal asset. Under **Search Results**, select the same universal asset or use the option to reuse the header. Check both placements in **Preview**.
2. Under **App Previews and Screenshots**, upload the PNGs in filename order for each display size. `Screenshots/Large` contains 1320 × 2868 iPhone 17 Pro Max captures. `Screenshots/Medium` contains 1206 × 2622 iPhone 17 Pro captures.
3. Paste the contents of `Promotional-Text.txt`, `Description.txt`, and `Keywords.txt` into the corresponding fields.
4. Use `App-Review-Notes.txt` in the App Review Information section. Plan for review of the physical cuff workflow. A recording of the full workflow on a physical iPhone can help demonstrate it.

The screenshots are native captures of Sanguine's interface on an iPhone simulator. The samples and Health outcomes are fictional, and the temporary capture build is separate from the app to submit.

The Xcode project currently reports version 0.1.0. Set the release build version to match the 1.0 App Store Connect record before archiving. App Store Connect also requires a support URL and a privacy policy URL. Apple requires an easily accessible privacy policy link within the app.

Apple references

- [Creative asset sizes and safe areas](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications)
- [Screenshot sizes](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications)
- [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/#privacy)
- [Product page text limits](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information)
