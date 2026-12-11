# Speak Duet basic usage counts

This directory documents the previous HTTPS collector for earlier builds. Current iOS builds use the [Spark GA4 reporting path](../../docs/speak-duet-analytics.md). The deployment instructions below apply only to the older collector.

The HTTPS function receives one counter delta per packet. It stores daily totals in the dedicated Firestore database `speak-duet-counts`. A separate receipt contains only an expiration date and deduplicates a random packet ID. The receipt expires four UTC midnights after its counter day. The endpoint accepts today and the preceding two UTC days. Google may take additional time to delete expired receipts. Daily aggregate totals remain available until the operator deletes them. The client stores pending counts locally, bounds the queue, and drops stale counts. A suspended or offline app may never deliver a count.

## Run a local demo

Use Node 22, Firebase CLI and Java 21+. From the repository root:

```sh
npm ci --prefix firebase/basic-usage
firebase emulators:start --only functions,firestore --project demo-speak-duet
```

In another terminal:

```sh
GCLOUD_PROJECT=demo-speak-duet FIRESTORE_EMULATOR_HOST=127.0.0.1:8085 npm --prefix firebase/basic-usage test
FIRESTORE_EMULATOR_HOST=127.0.0.1:8085 npm --prefix firebase/basic-usage run report -- demo-speak-duet 1 development 7
```

The Debug simulator accepts `BASIC_USAGE_ENDPOINT=http://127.0.0.1:5001/demo-speak-duet/us-central1/basicUsage` as an Xcode build setting. The synthetic UI journeys use a local sink to avoid uploading screenshots' fixture activity. Enable the loopback HTTP test with `TEST_RUNNER_SPEAK_DUET_EMULATOR_TEST=1` when running BasicUsageCountsTests on a simulator.

## Read the private report

For a hosted deployment, use an operator identity with read access to the named database and Application Default Credentials. Run `npm --prefix firebase/basic-usage run report -- speak-duet BUILD testflight 7` or use `app_store`. Reports cover UTC calendar days, including today. A distribution that StoreKit could not verify is reported as `unknown`. Firestore rules deny all mobile and public reads and writes. Reporting uses IAM. There is no public reporting URL.

* **First-run milestones** count each reached step once on installations sharing counts at Welcome. Early exits before the choice is visible and users who start sharing in Settings fall outside the funnel. An install, update or report-window boundary can separate milestones across builds or days. These totals are not a per-user conversion or retention report.
* **Screen visits** count entries and returns. **Last screen at background** can include locks, calls and switching apps. Neither measures a person's intent to quit.
* **Conversations** count fresh conversations that started listening or produced a typed translation, translated once, or translated both ways. Resuming a saved conversation counts separately on the first new listening or translation action. Replays are excluded. Comparing these counters with detailed GA4 uses different populations.

## Hosted rollout

1. Verify Blaze billing, choose the database location, and run the emulator tests. Set budget alerts and retain bounded function instance limits. The public write endpoint accepts only listed build numbers and bounded deltas. It has no installation identity; treat the counts as directional and allow for forged submissions.
2. Create the named database in the Firebase project. Deploy only its rules and TTL index from the root Firebase config. List the accepted distribution build numbers as strings in `approved-builds.json`. An empty production list closes ingestion. The emulator accepts build 1. Deploy the `basic-usage` Functions codebase. Use separate builds or projects for public and synthetic tests.
3. In Cloud Logging exclude the collector's Cloud Run request logs from storage across active sinks; review provider security logs, retention and IAM. The code does not log request bodies, network addresses, headers or individual activity. Inspect a real test request and its stored fields before rollout.
4. Set `BASIC_USAGE_ENDPOINT` in the Commerce local build configuration to the deployed HTTPS function URL. An empty endpoint disables the control and upload. With an empty `BASIC_USAGE_STOREFRONTS`, sharing is opt-in everywhere. Only list approved three-letter StoreKit storefronts if the rollout assessment supports using storefront as the eligibility signal. Storefront is the App Store market and does not establish a person's location or residency.
5. Review the candidate archive and App Store Connect **App Privacy** answers for Product Interaction used for Analytics, including both the unlinked counter and linked GA4 path. Publish the matching privacy disclosure before distributing a configured build. Recheck test uploads, migration, consent withdrawal and the private report on TestFlight.
