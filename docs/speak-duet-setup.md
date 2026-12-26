# Speak Duet commerce and accounts

This secondary repository uses the Speak Duet product name. Internal Swift
module/project names and existing local-history/settings keys remain LocalLingo
so existing data and the test suite continue to work.

## Implemented behavior

- Required, resumable onboarding explicitly selects a default language and a
  different conversation language. The app prepares the pair automatically and opens
  Face to Face after both translation directions are ready. Pairs that only support
  manual turns offer a labeled manual conversation instead.
- Language setup is available before purchase. Single-phone translation uses
  the existing conversation preview and subscription rules. Connect Phones
  requires an active plan to invite someone. Joining an invitation gives the
  guest access for that session only, without consuming their preview.
- Both plans unlock the same translation features. In the US the monthly plan
  is $8.99 and the yearly plan is $59.99 billed annually (about $5.00/month).
  Both have a seven-day introductory trial for eligible subscribers. StoreKit
  supplies localized prices, eligibility and signed entitlement deadlines.
- Existing history and replay remain available on expiry. The old device-local
  free pass no longer authorizes new translation.
- Optional Apple and Google authentication uses Firebase Authentication.
  Guests have no Firebase account. Sign-out does not cancel Apple billing.
- Accounts store identity only. Default language, settings, and history are
  not synchronized to Firebase. Usage sharing with Google Analytics for Firebase
  is optional for guests and account holders. Users confirm Basic Analytics and
  Advanced Analytics at the end of onboarding and can change either in Settings.
  Both use the existing GA4 stream. See the [analytics guide](speak-duet-analytics.md).
- Deletion reauthenticates, revokes Apple authorization when applicable,
  deletes the Firebase identity, and optionally erases local text history.

## Local development

```sh
cd ios
xcodegen generate
open LocalLingo.xcodeproj
```

Select the **Speak Duet** scheme and an iPhone simulator. Its Debug run action
loads `Config/LocalLingo.storekit`, allowing simulated purchases without a real
App Store product. Debug preserves the existing developer bundle/signing
override, and does not require registering the proposed permanent identity.

Without a matching Firebase configuration, Account explains that sign-in is
unavailable in this build and leaves guest access available. There is no fake
authenticated state. Live Apple sign-in also requires the Apple capability
and a paid developer team; the default free-Personal-Team Debug entitlement
does not enable it.

The unit tests inject a clock and verified entitlement states, and the
StoreKitTest suite exercises monthly and annual purchases, failed price
loading, and expiry. UI tests use isolated Debug-only subscribed and
unsubscribed fixtures and attach normal/accessibility screenshots.
These fixture launch arguments and storage are absent from Commerce binaries.
If the simulator StoreKitTest service cannot persist its test controls, the
purchase integration test explicitly skips with that reason. Entitlement
policy and failed-price-loading behavior still run in deterministic tests;
actual purchase/restore verification remains a device/TestFlight requirement.

```sh
make ios-test
make test-fast
```

The checked-in generated-workspace `Package.resolved` pins transitive packages;
`project.yml` pins Firebase 12.19.3 and Google Sign-In 9.2.0. Commerce uses
FirebaseAuth, GoogleSignIn and FirebaseAnalyticsCore. For consent checks and
the seven-day activation report, see the [GA4 verification guide](speak-duet-analytics.md).

## Distribution setup

See the [TestFlight tracker](speak-duet-testflight.md) for current completion
status and beta submission copy. Banking/tax setup is complete per user
confirmation; Paid Apps Agreement status and Firebase provider acceptance still
need confirmation and do not block independent release preparation.
The user-supplied Firebase app configuration is installed locally; the bundle
ID and Google callback have been validated and the Xcode project regenerated.

As of November 6, 2026, the user has confirmed registration of the permanent
bundle ID **com.ahanaroy.speakduet** under Ahana's account and creation of the
Speak Duet App Store Connect record. This Mac has a usable Apple Development
identity for Ahana Roy; its certificate identifies signing team **TXG4R2U7P3**.
The user confirmed that same Team ID in paid Apple Developer Program membership
details (Individual). An initial stale Personal Team classification blocked
provisioning, but the subsequent signed Organizer archive succeeded under the
same team. User reports App Store Connect distribution/upload completed;
Apple processing and TestFlight installation remain pending.
The ignored `Commerce.local.xcconfig` has been prepared with that team, bundle
ID, and monthly product ID. The user previously confirmed creation of
`com.ahanaroy.speakduet.monthly` under the original pricing. The two-plan
catalog and one-week offers still need configuration in App Store Connect.

Firebase provider setup can proceed in parallel with development, local
StoreKit testing, and release preparation. The matching Firebase file and
callback scheme and verified public privacy/support URLs are wired into
Commerce. The first candidate is prepared as `0.1.0 (1)` with an immutable release
build identifier; both standalone and Xcode-resolved Commerce preflight pass.
The signed Organizer archive was created and the upload completed per user
confirmation. TestFlight installation, sign-in, account deletion, and purchases
remain to be verified.

Complete the remaining setup under Ahana's accounts before distributing the
commercial build:

1. Confirm Sign in with Apple and Wi-Fi Aware are enabled for the registered explicit App ID
   and that any required developer agreements are accepted. Xcode can manage
   distribution signing through Organizer; the installed development
   certificate alone is not distribution signing verification.
2. The installed Firebase file identifies project `speak-duet` and the exact
   distribution bundle ID. Confirm Google and Apple authentication are enabled
   in that project's console. Complete Apple's provider credentials/return URL
   following the official instructions below. Apple private keys stay in
   provider configuration, never in the app or repository.
3. The matching `GoogleService-Info.plist` is installed in
   `ios/Resources/GoogleService-Info.plist` (Git-ignored) on this Mac, with
   `GOOGLE_REVERSED_CLIENT_ID` set to its exact `REVERSED_CLIENT_ID`. The app
   checks the bundle ID and callback scheme before initializing authentication.
   On another checkout, supply the ignored file and regenerate the project.
   A configuration for the Debug bundle is a different Firebase iOS app from
   the distribution bundle. Do not commit the local Firebase file.
4. In App Store Connect, update `com.ahanaroy.speakduet.monthly` to $8.99/month
   and create `com.ahanaroy.speakduet.annual` at $59.99/year for the US. Use the
   same subscription group and service level and set a one-week free introductory
   offer on both products. Check effective dates, existing subscriber pricing,
   availability and product review metadata. The development product IDs
   `speakduet.monthly` and `speakduet.annual` belong to the local StoreKit file.
5. The [Speak Duet privacy policy](https://ahana-roy-builds.github.io/speak-duet-support/privacy.html)
   and support FAQ are live at support commit `e4d9cd9`. On December 10 the served
   files matched the reviewed HTML. The support and privacy URLs are configured in Commerce.
   A dedicated support contact remains pending before public App Store release;
   beta pages use TestFlight feedback. Account identity
   goes to the chosen provider/Firebase; conversation content and history stay
   local. The old no-account/no-collected-data LocalLingo policy and TestFlight
   metadata are not suitable for this account-enabled build.
6. Complete `ios/Config/Commerce.local.xcconfig` with the provider callback
   scheme, public privacy/support URLs, final version/build numbers, and an
   immutable release build ID. The local file is prepared on this Mac; other
   checkouts can copy `Commerce.local.xcconfig.example` and supply their
   verified signing team. Use the standard Apple EULA or supply reviewed
   terms. Do not put credentials in this file.
7. Regenerate and archive the **Speak Duet** scheme, whose Archive action uses
   **Commerce**. Its preflight rejects missing/placeholder deployment values,
   mismatched/missing Firebase configuration, unsafe feature flags, and
   incorrect account privacy disclosures. Online translation, face-to-face,
   and the local LLM experiment remain disabled. Commerce uses the base eight
   languages; Hindi remains exclusive to Debug and the legacy PrivateBeta.

Commerce is uploaded to TestFlight and can graduate to the App Store using the
same bundle identity. TestFlight uses sandbox purchases and does not charge
testers. Authentication services must still be genuinely configured. The
existing legacy TestFlight/Release online-backend configurations retain their
own deployment requirements and are not the offline commerce archive path.

## Physical-device acceptance

Verify both sign-in providers, user cancellation, reauthentication, Apple token
revocation, account deletion, and subscription management. Confirm the app's
Apple account can differ from its App Store purchasing account. Test purchase,
restore on another device using the purchasing account, trial eligibility,
renewal, billing grace, refund/revocation, and cancellation.

After downloading models and verifying access, cold-launch in Airplane Mode
and translate continuously, manually, and through typed input. A product-price
loading error must not erase valid paid access. New translations stop at a
safe utterance boundary after access expires; completed text remains visible.
Once the last verified subscription deadline passes offline, reconnect to
verify renewal instead of silently granting an additional paid period.

### Connect Phones acceptance

Use two compatible iPhones running the same candidate. Confirm the signed
app has the Wi-Fi Aware Publish and Subscribe capabilities. The simulator
can exercise the coordinator and conversation UI with test doubles. Native
discovery, the pairing prompt, microphone selection, echo and audio routes
require both devices. See [Apple's peer-to-peer sample](https://developer.apple.com/documentation/wifiaware/building-peer-to-peer-apps).

1. Prepare English and Spanish on each iPhone and verify Pro on only the
   host. Keep Wi-Fi on, disconnect from access points and disable cellular
   data. Test again with Bluetooth off. Avoid streaming or screen mirroring.
2. Open Connect Phones from Face to Face on the host and Side by Side on
   the guest. Confirm Remember this partner starts off. Check the guest
   can dismiss the invitation paywall and still join. Select English on the
   host and Spanish on the guest.
3. Tap Invite a partner on the host. For a new phone, also tap Pair a new
   iPhone and follow the system PIN prompts. On the guest tap Join a
   conversation and select the host. When the picker closes, check that
   Connect Phones stays visible while connecting. The host should see
   Accept connection and the guest should see the wait for acceptance.
   Decline once, retry with the already paired phone, check the partner and
   languages and accept. Check that neither phone starts listening until
   both people tap Play. Also test Back during a pending join, then try
   again. Cancel should close setup and stop the pending connection.
4. Speak twice in English with a gap, then reply in Spanish. Expect one
   shared turn per utterance with text in both languages. Only the receiving
   iPhone should speak the translation. Repeat at different distances and
   with simultaneous speech. Verify no playback is picked up as a new turn.
   Try muting one phone and listening through earphones on the other.
5. Wait 20 seconds without speaking. Check both phones pause. Test explicit
   pause, locking a phone, unplugging earphones and briefly losing range as
   a translation completes. Reconnection should preserve the transcript,
   deliver an outstanding turn once, and wait for Play.
6. Save history on one phone only. Disconnect and check that the guest
   has no additional single-phone entitlement. Reopen the saved conversation
   on one phone and then reconnect. Only new turns should reach the other
   phone. Repeat with Remember enabled, then Forget the shortcut. Confirm
   a new invitation still requires acceptance.

## Official references

- [Firebase Apple authentication](https://firebase.google.com/docs/auth/ios/apple)
- [Firebase Google authentication](https://firebase.google.com/docs/auth/ios/google-signin)
- [Apple introductory offers](https://developer.apple.com/help/app-store-connect/manage-subscriptions/set-up-introductory-offers-for-auto-renewable-subscriptions/)
- [Account deletion](https://developer.apple.com/support/offering-account-deletion-in-your-app/)
- [StoreKit testing](https://developer.apple.com/documentation/storekit/testing-at-all-stages-of-development-with-xcode-and-the-sandbox)
