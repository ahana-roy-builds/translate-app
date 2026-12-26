# Verify Speak Duet usage sharing and seven-day activation

Basic Analytics and Advanced Analytics use the same GA4 app stream. The welcome and language setup screens collect no analytics. The final screen initially selects Basic only. Finish commits both choices. Users can change either in Settings. Upgrades keep an existing Advanced choice and leave the new Google basic path off on completed installations.

## Basic counts on Spark

With Basic alone, analytics storage and ad permissions are denied and collection is enabled. With Advanced on, analytics storage is granted for the SDK, so basic events can be associated with an installation if both switches are on. With both off, SDK collection is disabled. The SDK can supply automatic events and metadata. App counter events use a closed list of names prefixed with `basic_`. No transcript, audio, account identifier or language pair is passed to these counters.

Firebase already links the Speak Duet iOS stream (16491557881) to GA4 property 567625508 in account 418763168. Use the account that can see the Speak Duet project, then go to Firebase → Project settings → Integrations → Google Analytics → View link. If the Analytics website offers to create an account, switch to the linked login or have a property administrator grant Viewer access. [Firebase and Analytics user access](https://support.google.com/analytics/answer/9289234)

For everyday reporting, open Reports → Realtime → Event count by event name, or Reports → Events for processed history. Search for the app’s event names. Google may suppress or model activity when analytics storage is denied. A missing Basic event in DebugView or a change in an aggregate report cannot verify an installation ID or attribute an event to one test phone. [Realtime report](https://support.google.com/analytics/answer/9271392) · [DebugView and consent](https://support.google.com/analytics/answer/7201382)

For a device-side check, run the explicitly enabled `BasicUsageCountsTests/testBasicOnlyWithLiveFirebaseWhenRequested` on a development-signed Commerce build with the real Firebase configuration. Pass `TEST_RUNNER_SPEAK_DUET_LIVE_BASIC=1` to xcodebuild. The test requests three History visit events through the real SDK and checks that the SDK returns no Analytics app-instance ID. The test restores the app’s saved analytics choices. Select the Commerce configuration and pass `ENABLE_TESTABILITY=YES` when running its XCTest bundle. On December 10, the iPhone 13 Pro ran this check on development build 17 with Firebase Analytics 12.19.3. The SDK returned a nil app-instance ID. This verifies the client. Google’s receipt, exported identifiers and counts require independent server-side observations. [Firebase SDK identifier behavior](https://firebase.google.com/docs/reference/ios/firebaseanalytics/api/reference/Classes/FIRAnalytics#appinstanceid)

BigQuery is optional. For an event-level audit, enable a daily export under Firebase → Project settings → Integrations → BigQuery before collecting the test data. Use a non-debug test build and open History three times in Basic-only mode. After the daily export, inspect `privacy_info.analytics_storage`, `user_pseudo_id`, event parameters and automatic events. Expect denied storage, no persistent installation ID and three `basic_visit_history` events. Check opted-out and Advanced-only fresh actions separately. SDK delivery and export can be delayed. Sandbox tables expire after 60 days. [Firebase export setup](https://support.google.com/firebase/answer/6318765) · [GA4 export behavior](https://support.google.com/analytics/answer/9358801)

Replace the project, dataset and dates for your property:

```sql
SELECT event_date, event_name, privacy_info.analytics_storage AS storage_choice, COUNT(*) AS occurrences,
       COUNTIF(user_pseudo_id IS NOT NULL) AS with_pseudonymous_id
FROM `your_project.analytics_123456789.events_*`
WHERE _TABLE_SUFFIX BETWEEN '20261210' AND '20261217'
  AND platform = 'IOS' AND app_info.id = 'com.ahanaroy.speakduet'
  AND STARTS_WITH(event_name, 'basic_')
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3
```

Visits and background events count occurrences. They cannot show why someone left. Pre-Finish abandonment is outside the measured population.

## Set up the GA4 property

1. In Firebase project settings → Integrations → Google Analytics, verify the linked GA4 property. In GA4 Admin → Data streams, select the iOS stream for `com.ahanaroy.speakduet`. Record the property, stream, time zone and event-data retention setting. Confirm Google signals, ad personalization, Ads links and advertising data sharing are off. Speak Duet supplies no account User-ID or direct Apple Search Ads attribution. [Firebase collection controls](https://firebase.google.com/docs/analytics/ios/configure-data-collection)
2. In GA4 Admin → Data display → Reporting identity, choose **Device-based**. On iOS this counts Analytics app instances. A person using two installations can count twice. [GA4 reporting identity](https://support.google.com/analytics/answer/10976610)
3. In Admin → Data display → Custom definitions, create **Event**-scoped dimensions with these exact parameter names. Register them before inviting testers and allow 24–48 hours for reporting. Use the built-in Event name and App version dimensions. [GA4 custom dimensions](https://support.google.com/analytics/answer/14239696)

| Event parameter | Values or meaning |
| --- | --- |
| `release_channel` | `testflight`, `app_store`, `development`, `unknown`. Review unknowns separately. |
| `language_pair` | Traveler locale, underscore, partner locale. Order matters. |
| `layout` | `face_to_face`, `side_by_side`, `manual`, `connected_phones` |
| `outcome` | Onboarding readiness (`already_ready`, `downloaded`, `manual`) or an action’s result, such as `failure`, `cancelled`, `trial`, or `paid` |
| `elapsed_bucket` | Elapsed time range, from `under_5s` to `60s_or_more` |
| `plan` | `monthly` or `annual` |

Fields vary by event. History or layout events can omit the language pair. The app also supplies the channel as an SDK default after resolving it. Automatic events can carry that default alongside the SDK’s own fields. [App event definitions](../ios/Sources/Services/ProductAnalytics.swift) · [GA4 automatic events](https://support.google.com/analytics/answer/9234069)

## Verify on iPhone

| Action | Evidence to collect |
| --- | --- |
| Install fresh and turn both choices off before Finish. Use the app and relaunch. | Switch stays off. Check device SDK logs or network observations for absence of Analytics event uploads, including automatic events. Account or Apple service requests have separate purposes. |
| On a fresh onboarding run, enable Advanced Analytics and finish. Prepare English–Spanish, start listening and translate in each direction in one conversation. Repeat with English–Hindi in another layout. | Check one `onboarding_completed`, `listening_started`, `first_translation`, then `two_way_conversation`. Inspect fields and repeat a turn, replay, correct, open History and resume. Those repeat actions must not duplicate conversation milestones. |
| Cancel checkout, then complete an eligible sandbox trial or purchase. Restore and relaunch. | Check `checkout_result` for cancellation and the verified `trial` or `paid` outcome. Restore uses `restore_result`. An SDK-generated `in_app_purchase` may also occur. Count verified app outcomes once and keep automatic revenue events separate. |
| Turn sharing off under Settings → Privacy & Support → both analytics switches. Perform fresh actions, relaunch and repeat. | Verify collection remains off and no events from actions after withdrawal arrive. Already-uploaded events can remain visible. Inspect opted-in payloads for unexpected text, audio, account IDs, IDFA/IDFV or automatic screen names. |

For per-event inspection with Advanced enabled, run an Xcode device build with a matching Firebase plist and the launch argument `-FIRDebugEnabled`. Use DebugView, then launch once with `-FIRDebugDisabled`. The regular Debug bundle has a different ID from Commerce. For TestFlight, install the distributed build normally and use GA4 Realtime, then processed reports. Check the actual `release_channel` on the onboarding and completion events. Record build, channel, test times, expected/observed counts, and any missing fields. A successful DebugView run alone does not verify TestFlight delivery. [Firebase DebugView](https://firebase.google.com/docs/analytics/debugview)

## Build the seven-day activation report

In Explore → Funnel exploration, create a **closed** two-step funnel. Filter to the iOS stream and `release_channel = testflight`. Step 1 is `onboarding_completed`. Step 2 is **indirectly followed by** `two_way_conversation` **within seven days** across sessions. The second event requires successful translations in both directions in the same conversation. Intervening steps are optional for this metric. Duplicate the report for `app_store`. [GA4 funnel exploration](https://support.google.com/analytics/answer/9327974)

Report **distinct installations reaching step 2 ÷ distinct opted-in installations entering step 1**, with both counts. Restrict step 1 to the onboarding cohort dates and extend the exploration end date seven days beyond the final entry date. For example, count June 1–7 entries and observe through June 14. Exclude incomplete cohorts. A later Settings opt-in without an onboarding event, an opted-out download and a TestFlight invitation all fall outside the denominator. Report zero entrants as “no eligible installations.”

For drop-off, make a second funnel with `listening_started` and `first_translation` between the two activation steps. Use a free-form exploration for `pair_download_finished` by outcome and language pair, `turn_latency` by elapsed bucket and layout, and `history_opened` versus `history_resumed`. Compare `paywall_presented`, `plan_selected`, `checkout_started` and `checkout_result` by plan where present. Keep restores outside new-purchase counts.

## Interpret the counts

| Question | How to read the events |
| --- | --- |
| How often do two phones connect? | Compare `connect_phones_opened`, `partner_connected`, `connection_interrupted`, `partner_reconnected` and `connection_ended`. Each phone reports independently under its own consent. Filter conversation events by `connected_phones`. |
| What happens during later language downloads? | Break down `pair_download_finished` by `outcome` and `language_pair`. `onboarding_completed` distinguishes a pair already available, a completed download and a manual setup. |
| Does the tour help people start? | Compare `tour_started`, `tour_completed` and `tour_skipped`, then look for `listening_started`. A typed turn can reach `first_translation` without opening the microphone. |
| Why did listening stop? | `listening_paused` distinguishes a user pause, silence and interruption. `conversation_error` reports only `permission_denied`, `assets_unavailable`, `no_speech`, `recognition_failed`, `translation_failed` or `other_error`. |
| How long do translations take? | `turn_latency` buckets the time from the speech endpoint to the committed translation. On spoken turns `first_translation` can also include a bucket from the first microphone start. Neither event includes exact timestamps from the conversation. |
| Do people return to conversations? | `history_opened` is a tap on a saved conversation. `history_resumed` requires starting the microphone or committing a new turn after opening it. Replaying an existing translation produces `translation_replayed`. |
| Which plan do people buy? | Count `checkout_result` filtered to `trial` or `paid`, with `plan` as the breakdown. `pending` can precede a final result. The app matches delayed approvals to a local request by plan, purchase date and consent revision. An independent same-plan purchase can occasionally match. Use App Store Connect for renewal revenue and trial-to-paid billing. |

The [updated policy](https://ahana-roy-builds.github.io/speak-duet-support/privacy.html) is live. Before distributing the build, generate the signed archive’s privacy report in Xcode Organizer, and reconcile it with observed SDK behavior and the [Commerce disclosure inventory](speak-duet-testflight.md#privacy-disclosure-inventory). Update the App Privacy answers in App Store Connect. [Apple App Privacy details](https://developer.apple.com/app-store/app-privacy-details/) · [Firebase guidance for Apple disclosures](https://firebase.google.com/docs/ios/app-store-data-collection)
