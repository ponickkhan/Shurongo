# Measuring the Shurongo pilot

## Automatic reports with Firebase

This integration is disabled by default. A normal build with a Firebase client for backups alone cannot offer Firebase reporting. The developer has to choose **Start & share automatically** in **Shurongo → Usage & Privacy**. Existing local reports stay local. A new destination requires new consent. There is no periodic heartbeat.

Each enrollment gets a separate anonymous Firebase login. Shurongo saves its refresh credential in the login Keychain, separately from backup credentials. It writes one document under `shurongoPilotV1/<anonymous uid>` and retries the same document after a lost reply. The document contains `joined` and only milestones reached so far. The possible fields are `connected`, `triedAgents`, `agentResult`, `both`, `day7`, `week7`, `day30` and `week30`. Every field stores the same UTC enrollment day. **View Firebase fields** shows this data. The local export receipt and personal account stay out of these writes.

Google handles network addresses, authentication and write timestamps. Treat the reports as pseudonymous. **Stop & clear** cancels future sends and clears the local report and active reporting login. Previously submitted documents and anonymous accounts may remain. Set a deletion date, disclose it to testers and remove old documents, accounts and dashboard snapshots at the end of the study.

### Local verification

Start a fresh Firestore emulator with project ID `demo-shurongo`, listening only on 127.0.0.1, using [firestore.rules](../firestore.rules). Run the following with its port. This test uses fake identities and never contacts the hosted service.

```sh
python3 -IB Tests/FirebasePilot.py 8080 build/FirebasePreview.html
```

It checks ownership, backup isolation, replays, invalid writes, blocked client reads and the dashboard counts for three simulated enrollments. The Swift usage tests exercise consent, retry, login renewal and clearing without using real credentials.

### Before a live pilot

1. Review anonymous sign-in, quota abuse and the [anonymous account cleanup policy](https://firebase.google.com/docs/auth/web/anonymous-auth#automatic-clean-up) for the full 37-day measurement window. The anonymous identity needs to survive through day 36. Confirm the Apple client can use Auth, token refresh and Firestore. Review existing access rules and preserve unrelated protections.
2. Only after project approval, enable anonymous sign-in and deploy the reviewed rules. Verify test enrollment and backup isolation before inviting participants. Anonymous users can submit fabricated data. This is a product signal, unsuitable for billing or identity verification.
3. For the pilot build set `SHURONGO_FIREBASE_USAGE=1` with a validated Apple client at `SHURONGO_FIREBASE_PLIST` or `build/GoogleService-Info.plist`. Leave `SHURONGO_USAGE_URL` unset. Shipping the app, enabling sign-in and deploying rules are separate steps.

### Private dashboard

On a trusted Mac with Python 3.9+ and the Google Cloud CLI signed in as an authorized project maintainer, open [UsageDashboard.command](../Tools/UsageDashboard.command). It reads the project ID from the Apple client or installed Shurongo app. For an explicit project, run `Tools/UsageDashboard.command --project PROJECT_ID`. Reopen the command to refresh. A failed request leaves the previous snapshot on disk.

The command makes 13 [aggregate queries](https://firebase.google.com/docs/firestore/query-data/aggregation-queries) at one Firestore snapshot time. It writes only totals, the project name and reporting date to `build/private-dashboard/Pilot.html` with owner-only file permissions. No access token or individual reports appear in the HTML. Keep it private. No dashboard service runs and no admin credentials ship in Shurongo. Cloud IAM access can extend to other collections, so use an existing trusted maintainer account. App clients cannot read the pilot collection. Keep Firebase counts separate from manual exports to avoid double counting.

## Manual pilot without hosting

Open [PilotDashboard.html](../Tools/PilotDashboard.html) locally in a browser. Try the sample, or choose one or more JSON files testers explicitly shared. The offline dashboard keeps receipts in memory only. Close the tab to forget them. Store the original files privately, outside Git. Reopen all of them for each review. Samples and real imports stay separate.

Ask volunteers to start a local report **before** connecting, then share an initial export even if setup failed. Ask for updated exports after their first session and after days 13 and 36. Invite everyone to follow up, including those who stopped using the app. A visit just to export still counts as a foreground visit. Self-selection, manual follow-up and missing reports all bias this sample. Do not infer retention for all downloads. A locally counted visit becomes visible to you only when you receive an updated report.

## Metric definitions

- An enrollment starts at consent. A random UUID v4 receipt identifies a local export. Firebase uses a separate anonymous login. Neither requires a personal account or machine ID. Two Macs or an opt-out followed by rejoining can count twice.
- Connected means the SSH terminal received its authenticated login signal. Saving a host, opening a local shell, running Monitor or testing a connection does not count.
- Tried Agents means an accepted question in the desktop Agents chat, even if denied or unsuccessful. Opening Agents and preparing a draft do not count. A completed tool request requires at least one authorized result and a closed tool session. External MCP sessions are outside this measure.
- Activation rates count each flag once against all received enrollments, regardless of order. Both means that both flags have been observed.
- Day zero is the opt-in UTC calendar day. An app foreground activation on UTC day 7 or 30 counts for that day. The wider windows are days 7–13 and 30–36 inclusive. Leaving a window open overnight does not count as returning. Rates include only receipts for which the complete period ended before today. A blank denominator is pending, never zero percent.
- For standalone uploads and file exports, the fields are version 1, receipt, joined (UTC days since 1970), connected, triedAgents, agentResult, day7, day30, week7 and week30. All seven milestones are booleans. Reimporting an older report cannot erase a newer success.

## Optional standalone receiver

Python 3.9+ with SQLite 3.24+ is enough. These commands run from the repository root. The demo uses an in-memory database and cannot add test participants to real counts.

```sh
mkdir -p build
python3 Tools/usage.py demo --html build/sample.html
python3 Tools/usage.py import /path/to/reports/*.json --html build/results.html
python3 Tools/usage.py report --html build/results.html
python3 Tools/usage.py serve
```

The server only accepts POST /v1/usage on 127.0.0.1:8765. It has no network read or dashboard route. Use --db to put the SQLite file in a private directory outside version control. Run report on that host to generate a private snapshot. SQLite stores a SHA-256 digest of each random receipt, the enrollment day and cumulative flags. The receiver rejects unknown fields and oversized inputs. It cannot verify unique humans or honest clients. Keep the pilot small, protect the endpoint against spam and do not base billing on these counts.

For enrollment from other Macs, first provision a trusted HTTPS reverse proxy forwarding this path only. Turn off request, address and body logging at the edge, cap body size at 1024 bytes, and rate-limit incoming traffic. Keep reports access-controlled. Delete exports and the pilot database after the agreed study period. Disclose the destination, retention period and contact to testers before collecting data.

Set SHURONGO_USAGE_URL at build time to the complete HTTPS endpoint ending in /v1/usage. No URL is bundled by default. The client only offers automatic sharing for a configured endpoint. It uses an ephemeral session, rejects redirects, and remembers consent for that exact endpoint. A changed destination requires fresh consent. On an unavailable network the latest snapshot stays local. Retry from Usage & Privacy or on a later foreground visit or milestone after five minutes. A 204 response acknowledges the current snapshot. No scheduled heartbeat runs. Opting out cancels pending work and deletes the local report. Already received copies may remain.
