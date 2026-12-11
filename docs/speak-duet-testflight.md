# Speak Duet TestFlight preparation

This checklist applies to the **Speak Duet**
scheme and **Commerce** archive configuration in this secondary repository.
The legacy LocalLingo PrivateBeta/TestFlight release records are separate.

## Earlier release preparation

This table records earlier Commerce setup and upload checks. For the analytics
candidate, use the tester copy below and check the build actually offered in
TestFlight. A build number on an installed device alone does not establish
external availability.

| Item | Status | Evidence / next action |
| --- | --- | --- |
| Ahana's paid developer account | Membership confirmed — user | Membership details show Team ID `TXG4R2U7P3`, Apple Developer Program, Individual enrollment. The subsequent Organizer archive succeeds under the same team. |
| Development signing identity | Signed Organizer archive created | Latest matching archive, created November 6 at 7:41 PM local time, records Ahana's Apple Development identity and team `TXG4R2U7P3`. User subsequently reports the App Store Connect distribution/upload finished. |
| Physical iPhone connection | Ready; user reports setup working | Connected iPhone is USB-paired with Developer Mode enabled and developer services available. Xcode lists it as a compatible Speak Duet destination. User reports working after project/device guidance; detailed Commerce authentication and purchase checks are not confirmed. |
| Bundle ID | Registered, user confirmed | `com.ahanaroy.speakduet` |
| App Store Connect record | Created, user confirmed | Speak Duet; account is Ahana's. |
| Subscription catalog and introductory offers | Monthly exists. New pricing, annual product and offers need App Store Connect setup. | US$8.99/month and US$59.99/year, both with a one-week introductory trial in the same group. |
| Banking and tax | **Completed — user confirmed** | User reports both setup tasks complete. Apple's processing/approval status has not been independently checked. |
| Paid Apps Agreement | Status confirmation pending | Confirm it shows Active before accepting sandbox purchase results. Banking/tax completion alone does not confirm the agreement status. |
| Firebase app configuration | Installed and validated | User supplied project `speak-duet` plist. Bundle and callback match Commerce; Xcode includes it as an app resource. File remains ignored and untracked. |
| Firebase providers and live authentication | **In progress** | User reports Apple console checklist through step 3 complete: app capability, Services ID setup, and Sign in with Apple key creation. Actual Services ID/Key ID and Firebase provider save are not independently verified. Firebase Apple/Google provider confirmation and device testing remain. |
| Local Commerce signing settings | Prepared | Ignored override contains bundle ID, Team ID, and monthly product ID. |
| First TestFlight candidate configuration | Prepared; unsigned archive verified | Version `0.1.0 (1)`, release ID `speakduet-0.1.0-1-20261107T033540Z-fab28392` after correcting archive-script inputs. Configuration preflight and the full unsigned Commerce archive pass. Bundle name/identity/version, Firebase resource, and Commerce privacy manifest were verified in that local check. Signed Organizer archive and upload are tracked below. |
| Privacy/support pages | Updated policy and FAQ published | Both live HTML files matched the reviewed copies in support commit `e4d9cd9` on December 10, 2026. |
| App Store Connect URLs and App Privacy | Build 17 draft and preview verified | All 12 detailed rows, the preview and the privacy policy URL match the archive worksheet. GA4 provider settings and publication still need confirmation. |
| TestFlight copy and review notes | Drafted below | Enter contact details only into App Store Connect, after final device verification. |
| Final Commerce archive and upload | **Uploaded; reached beta review — user confirmed** | Organizer archive metadata confirms `com.ahanaroy.speakduet`, `0.1.0 (1)`, Ahana's development signing identity and team `TXG4R2U7P3`. User reports successful upload and subsequently Waiting for Review under TestFlight → Builds → iOS. Installation remains unverified. |
| External TestFlight review | **Waiting for Review — user confirmed** | Build is submitted to TestFlight App Review. Approval, automatic-notification setting, actual tester invitations, and external installation are not yet confirmed. |

The table preserves the setup targets and confirmations recorded at the time.
For the offer available to a tester, use the terms on Apple's purchase sheet.

Local site verification passed: both pages' links, anchors, and image/CSS
assets resolve; public HTML contains no personal email address, old-account
URL, or deployment placeholder. Browser checks covered 390px phone and 1280px
desktop layouts, the subscription FAQ, page navigation, and dark appearance.
Phone pages had no horizontal overflow or broken images; the browser console
reported no errors. These checks covered the original published site.

- Support: https://ahana-roy-builds.github.io/speak-duet-support/
- Privacy: https://ahana-roy-builds.github.io/speak-duet-support/privacy.html

## Remaining release work

- [x] Receive and validate `ios/Resources/GoogleService-Info.plist` for the
  permanent bundle; set its exact reversed client ID in the Commerce override.
- [ ] Verify Apple capability, Firebase Apple provider Service ID, Team ID,
  key ID/private key, and return URL. Private signing keys stay out of the repo.
- [x] Complete banking and required tax forms (user confirmed).
- [x] Resolve Xcode's stale Personal Team signing blocker: a subsequent
  Organizer archive succeeds under Ahana's confirmed team.
- [ ] Confirm Paid Apps Agreement is Active and banking/tax processing has
  completed for sandbox purchase testing. TestFlight transactions do not charge.
- [x] Publish the privacy/support site, verify public HTTPS responses and
  assets, and configure the actual URLs in Commerce.
- [ ] Confirm a dedicated support contact before public App Store release.
  TestFlight feedback remains the beta contact route.
- [x] Inspect all embedded privacy manifests in the signed Commerce build 17 archive.
- [x] Compare the December 10 App Privacy draft with the build 17 inventory.
- [x] Verify the five edits in the updated App Store Connect draft.
- [x] Verify the corrected product page preview shows Location only under Data Linked to You.
- [ ] Confirm GA4 sharing settings and record publication for the applicable store version.
- [ ] Verify consent on a device, check the TestFlight stream, and set up
  the [seven-day activation report](speak-duet-analytics.md).
- [x] Prepare version/build `0.1.0 (1)` and an immutable release build ID for
  the first upload candidate. Issue a fresh candidate ID for later changes.
- [ ] Test physical-device language preparation and offline translation,
  optional sign-in, sign-out, reauthentication, Apple revocation, and deletion.
- [ ] Verify live product fetch, trial eligibility, purchase, restore,
  accelerated renewals, cancellation, expiry, and refund/revocation.
- [ ] Capture the paywall when translation access is requested. Compare both
  billing periods, the full annual price, renewal terms and any trial shown
  with Apple's purchase sheet for the selected plan and sandbox account.
- [x] Archive Speak Duet using Commerce and automatic signing under Ahana;
  matching signed Organizer archive metadata verified.
- [x] Upload using Organizer's App Store Connect distribution workflow
  (user confirmed completion).
- [x] Build passed processing far enough to reach TestFlight App Review
  (user reports Waiting for Review; individual compliance answers not inspected).
- [ ] Install through an internal TestFlight group and perform the smoke test.
- [x] Submit the external build to TestFlight App Review (user reports
  Waiting for Review).
- [ ] Receive beta review approval and notify/invite external testers.
  Email invitations are the current intended rollout; automatic notification
  has not been confirmed.

The standalone Commerce preflight and the check using actual Xcode-resolved
Commerce settings both pass for the prepared first candidate. This is configuration
validation, not a signed-archive or provider-login result. The repository
scanner permits only a schema-validated Firebase client file at the canonical
resource path when it is both Git-ignored and untracked. Tracked copies,
unexpected fields, wrong callback values, and other embedded credentials stay
blocked.

Xcode's resolved Commerce settings have also been checked against the supplied
plist: bundle ID, signing team, monthly product ID, Google callback, and Commerce
compilation condition match. All 61 script tests and the repository structural
checks pass with the ignored Firebase file installed.

## Next console setup: Firebase providers

Open [Authentication providers for project speak-duet](https://console.firebase.google.com/project/speak-duet/authentication/providers)
using the Google account that owns the project. Confirm Google is enabled.
Complete Apple provider configuration following
[Firebase's Apple instructions](https://firebase.google.com/docs/auth/ios/apple).

1. In [Apple Identifiers](https://developer.apple.com/account/resources/identifiers/list),
   Sign in with Apple is enabled for `com.ahanaroy.speakduet` (user confirmed).
2. Services ID setup is complete through this step (user reported). Suggested description:
   `Speak Duet Authentication`; suggested identifier:
   `com.ahanaroy.speakduet.auth`. The actual identifier has not been independently
   verified. Enable Sign in with Apple for it, choose the app's primary App ID,
   and configure:

   | Field | Value |
   | --- | --- |
   | Domain | `speak-duet.firebaseapp.com` |
   | Return URL | `https://speak-duet.firebaseapp.com/__/auth/handler` |

3. Sign in with Apple key creation is complete (user reported). In
   [Apple Keys](https://developer.apple.com/account/resources/authkeys/list), record its Key ID
   and securely retain the downloaded `.p8` file outside the repository.
4. In Firebase Authentication → Sign-in method → Apple, enable the provider
   and supply the actual Services ID, Team ID `TXG4R2U7P3`, Key ID, and private
   key in OAuth code flow configuration. Save these in Firebase, not app code.
5. Test Apple/Google sign-in, cancellation, sign-out, and account deletion on a
   physical device with the configured Commerce build. The plist alone does
   not verify these server-side settings.

## First TestFlight upload in Xcode

Resolved signing blocker: the user's first archive reported that Personal Teams
cannot use Sign in with Apple and that no development profile exists for the
bundle. Xcode's local team cache marks `TXG4R2U7P3` as free; the user separately
confirmed the exact same Team ID in paid Apple Developer Program membership
details. A subsequent signed Organizer archive succeeded under that same team.
Individual paid enrollment is valid; no Team ID or Firebase Team ID change was
needed. User subsequently completed App Store Connect distribution/upload;
Apple processing and TestFlight installation are the next steps.

An independent unsigned archive check found the deployment preflight was denied
access to the Firebase client plist and Commerce privacy manifest. Both are now
declared as build-script inputs, with Firebase required only in Commerce so
other builds still work without a local Firebase file. Script sandboxing stays
enabled. The project was regenerated and all 61 script tests plus repository
validation pass. The unsigned Commerce archive also succeeds, including the
sandboxed preflight. Its bundled app identity/version, matching Firebase
resource, and Commerce privacy manifest were checked. A subsequent signed
Organizer archive was created and uploaded per user confirmation; the unsigned
`/tmp` verification archive remains a local build check.

1. Open this repository's `ios/LocalLingo.xcodeproj` and select **Speak Duet**.
   In Product → Scheme → Edit Scheme → Archive, confirm **Commerce** is the
   build configuration. Select a physical iPhone or **Any iOS Device**.
2. Choose Product → Archive. When complete, select the newest archive in
   Window → Organizer → Archives. Its internal app/project name may still be
   LocalLingo; verify bundle `com.ahanaroy.speakduet`, version/build, and team
   Ahana Roy instead of relying on that name.
3. Choose Distribute App → **App Store Connect** (the label shown in this
   installed Xcode; other versions call it TestFlight & App Store), which
   supports the planned internal and external rollout. Use Ahana's account/team and
   automatic signing. Complete Xcode's review and Distribute/upload step.
   The custom equivalent is App Store Connect → Upload.
4. In App Store Connect → Speak Duet → TestFlight, wait for build processing
   and resolve any applicable export-compliance prompt. Uploading the build
   does not itself submit a public App Store release.
5. Create an internal testing group, add the processed build and eligible
   App Store Connect users, then install using TestFlight and verify the
   Commerce flows. Keep actual account/provider and transaction results in
   the remaining acceptance checklist above.
6. For external email invitations, enter beta test information, feedback
   email, and review contact. Add the build to an external group and submit
   it to TestFlight App Review; invite testers after approval.

See [Apple's distribution workflow](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases).

## Privacy disclosure inventory

For the analytics candidate, the Commerce manifest includes the following
app and SDK uses. Account rows and analytics rows have different purposes.
The signed Commerce 0.1.0 (17) archive passed strict signature verification on
December 10. Its 21 embedded privacy manifests declare 12 distinct collected
data types. The table includes their overlapping purposes. The app defaults
in the archived Info.plist disable analytics collection, analytics and ad storage,
IDFV collection, ad personalization, ad network registration and automatic screen
reporting. The runtime applies the choices saved at Finish.

| Source | Declared data | Linked | Declared purposes |
| --- | --- | --- | --- |
| Commerce account | Name, email address, user ID | Yes | App functionality |
| Advanced Analytics | Device ID (Analytics app-instance ID), product interaction, coarse location | Yes, via installation | Analytics |
| Advanced Analytics | Performance data (elapsed time ranges), other diagnostic data (failure outcomes), purchase history (checkout and possible automatic StoreKit events) | Yes, via installation | Analytics |
| Basic Analytics | Product interaction | With Basic alone, the app asks the SDK to deny analytics storage. With Advanced also enabled, events can be linked to an installation | Analytics |
| Google Sign-In 9.2.0 | Name, email address, phone number, coarse location | Yes | App functionality |
| Google Sign-In 9.2.0 | User ID, other data types | Yes | App functionality and analytics |
| Google Sign-In 9.2.0 | Device ID, other usage data | Yes | Analytics |
| Firebase Auth 12.19.3 | User ID | Yes | App functionality |
| Firebase Auth and Firebase Installations 12.19.3 | Other diagnostic data | No | Analytics |

The updated December 10 screenshots show all twelve types. Purchase History,
Product Interaction, Performance Data and Other Diagnostic Data each show
Analytics and linkage. Coarse Location shows both intended purposes and
linkage. The corrected preview shows a single Data Linked to You section
with all seven categories, including Location, Purchases and Diagnostics.
The intended configuration uses none of the twelve types for tracking.

All these inspected manifests declare no tracking. Their declarations do not
prove that every field is collected in every app flow. Use them as the
conservative starting point for App Store answers and verify the final
archive/provider settings. The app does not request phone, contacts, or GPS
permissions or extra Google scopes. With Advanced Analytics on, the SDK uses a
pseudonymous installation ID. The app supplies no Firebase Auth UID or other
account ID to Analytics. Analytics has IDFA support excluded and IDFV collection,
automatic screens, and ad personalization disabled. Auth and Google Sign-In
perform their own processing independently of the analytics switches.

Conversation audio/text/history remain on-device. StoreKit purchase evidence
is checked locally with Apple and is not sent to a developer backend in
Commerce. Evaluate support information and Apple/TestFlight diagnostics based
on the final support route and Apple's disclosure definitions; do not reuse
the legacy app's "no data collected" answers. Include optional collection in
the App Privacy answers and check linkage, purposes, and tracking across all
partners. [Apple App Privacy details](https://developer.apple.com/app-store/app-privacy-details/)
and [Google Analytics iOS disclosures](https://support.google.com/analytics/answer/10285841).

## App Store Connect copy

Draft for the candidate with Basic Analytics and Advanced Analytics on the
final setup screen. Before sending invitations, check that the public support
and privacy pages describe the controls in the build assigned to the group.

### Beta description

Speak Duet is an iPhone conversation translator with on-device speech
recognition, translation, and spoken playback. Choose a default language and a
conversation language, download the required Apple language resources, and
take turns speaking in Face to Face or Side by Side. The app also offers manual
microphone turns, typed input, and optional text-only history.

Supported base languages are English (U.S.), Spanish (Spain), French (France),
German (Germany), Italian (Italy), Portuguese (Brazil), Japanese, and Korean.
On builds that offer Hindi (Beta), it pairs with English. Use an iPhone
running iOS 26 or later. Available pairs and voices depend on the build,
device and installed Apple language resources.

When prompted for translation access, choose Monthly or Annual or restore
your subscription. Apple's confirmation sheet shows the local price, billing
period and any trial for the selected plan and account. TestFlight purchases
use Apple's sandbox and do not charge testers. You can translate as a guest.

If setup shows “Choose what you share,” Basic Analytics starts selected and
Advanced Analytics starts off. Basic sends Google Analytics individual events
for usage counts. Advanced uses an installation ID to group activity across
sessions, including details such as language pairs. Finish confirms your
choices. Tap “Finish without sharing” to decline both in one step. You can use the same
features either way and change your choices in Settings → Privacy & Support.
If you already finished setup in an earlier version, updating from
“Share usage data” or “Share detailed analytics” keeps that choice for Advanced
Analytics and leaves the new Basic Analytics off. Apple handles TestFlight
usage and crash reports separately. Speak Duet explains its analytics choices
in the privacy policy. https://ahana-roy-builds.github.io/speak-duet-support/privacy.html#analytics

### What to test

1. On a fresh setup, choose English and Spanish and prepare the pair. At
   “Choose what you share,” check that only Basic Analytics starts selected.
   Try the switches and check that the Finish button names your choice.
   Close and reopen before finishing to check that your draft is restored.
   To decline, tap “Finish without sharing.” If you use
   VoiceOver or larger text, check that you can identify each switch's state
   and reach the Finish button.
2. If updating an installation that already finished setup, note the switch
   labels and settings before updating. After updating from “Share usage data”
   or “Share detailed analytics,” check that Advanced Analytics kept that
   choice and the new Basic Analytics is off, even if the old build offered
   “Share basic usage counts.” Use Settings → Privacy & Support to change
   either choice. Reopen and check that your choices persist. If the labels
   differ, include the labels and installed build number in your feedback.
3. Try a turn in each direction in Face to Face and Side by Side. Check
   language detection, pause, resume and playback. Try manual and typed
   turns. With the pair ready and translation access active, repeat in
   Airplane Mode. Change the default language in Settings and check that it
   persists independently of the active conversation pair.
4. Try guest use. If testing optional sign-in, try Apple or Google,
   cancellation and sign-out. With a test account and sample text, try
   saving, sharing and deleting history, and the account-deletion flow.
   If you sign in on a second device, check that local history stays on the
   device where you saved it.
   Leave private conversation content out of feedback.
5. When a paywall appears, select Monthly and Annual in turn. Check the
   displayed period, full renewal price and any trial against Apple's
   confirmation sheet before authorizing a sandbox purchase. Try restore,
   cancellation and expiry. Check that saved text is still readable after
   translation access ends.

### Beta review notes

Speak Duet uses bundle ID `com.ahanaroy.speakduet` under Ahana Roy's account.
Select the Commerce build. Guests can use the app without a Speak Duet
account or demo credentials. Purchasing or restoring uses an Apple Account.

Use a physical iPhone running iOS 26 or later. Complete setup with English
(U.S.) and Spanish (Spain), allow microphone access, and
keep the device online while preparing Apple language resources. Once the pair
reports ready and translation access is valid, try Face to Face and Side by
Side, then test offline continuous, manual, and typed translations.

The plan IDs are `com.ahanaroy.speakduet.monthly` and
`com.ahanaroy.speakduet.annual`. The local StoreKit fixture uses a seven-day
trial on both plans. In TestFlight, review the price, billing period, trial
eligibility and terms Apple presents for the account and storefront.
Signing out or deleting the optional Speak Duet identity does not cancel
Apple subscription billing.

Speak Duet processes conversations on the iPhone. Users can explicitly share
conversation text through the system share sheet. Optional accounts use the
selected sign-in provider and Firebase Authentication.

On the final setup screen, choose either analytics option, both, or neither.
With Basic alone the app requests denied analytics storage from Google's SDK.
With Advanced enabled, the SDK can associate events, including Basic events
when both are enabled, with an installation across sessions. Review or change
the choices in Settings → Privacy & Support. That section also links to the
privacy policy. Apple's TestFlight crash and usage reporting is independent
of these switches. [Apple’s TestFlight privacy notice](https://www.apple.com/legal/privacy/data/en/test-flight/)

### Private fields to enter directly in App Store Connect

- Beta feedback email: dedicated support alias; visible to invited testers and
  used as invitation reply-to. It is not the private review contact field.
- Beta review contact: actual first/last name, phone, and email. Keep these out
  of repository files and public pages.
- Sign-in required: No, because guest access is supported.
- Privacy policy and support URLs: use verified live Speak Duet pages once
  published. Do not enter a proposed hostname as if it were live.

## References

- [Apple sandbox availability requirements](https://developer.apple.com/documentation/technotes/tn3186-troubleshooting-in-app-purchases-availability-in-the-sandbox?changes=_7)
- [TestFlight test information](https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-test-information/)
- [Apple privacy definitions](https://developer.apple.com/app-store/app-privacy-details/)
- [Firebase privacy information](https://firebase.google.com/support/privacy)
- [Pinned Google Sign-In manifest](https://github.com/google/GoogleSignIn-iOS/blob/9.2.0/GoogleSignIn/Sources/Resources/PrivacyInfo.xcprivacy)
