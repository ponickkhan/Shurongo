# Optional accounts and encrypted backups

The first empty workspace shows Get Started once. Afterward, reopen it from Help. You can use SSH, SFTP, Amazon S3, the terminal, file editing, sharing and local backups without a Shurongo account.

## Save or restore connections

Open **Account** (⌘7). Choose **Save to file** to write an encrypted .shurongo file anywhere on your Mac, or **Restore from file** to review one.

On builds with online accounts, choose **Sign in with Google** for a new or existing account. Shurongo asks macOS for a normal browser session so you can use a Google login you already have. Your default browser handles sign-in if it supports [Apple web authentication sessions](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession/). Otherwise macOS uses Safari. Google may still ask for confirmation. Right-click the Google button and select **Choose a Google account** to switch accounts. Shurongo requests identity and email only.

For email, choose **Use email** and sign in or select **Create account**. Use a unique password of at least 12 characters. Follow the verification email and choose **Check verification**. Use **Forgot password?** to request an email reset. By default, quitting ends your Shurongo session. To reconnect automatically, select **Stay signed in on this Mac** before signing in. Shurongo stores the Firebase refresh token in this Mac’s login Keychain and renews the session when you open Account. Choose **Sign out** to remove it. If access fails, retry or forget the saved sign-in. Your browser keeps its own Google sign-in.

Once verified, select **Online** under **Connection backup** and choose **Back up online** or **Restore online**. There is one manual snapshot per account. Find **Delete online backup** in the online backup menu. Replacing or deleting it is permanent. Keep a separate file backup. Use a long, unique backup password and save it in a password manager. The app cannot recover this password. An email reset will not unlock an encrypted backup.

A snapshot includes project layouts, saved target labels, remote file bookmarks and SSH environment labels. It contains SSH addresses, ports and names, SFTP addresses and remote folders, Amazon S3 bucket names, regions and prefixes, groups and favorites. It skips custom storage endpoints. It excludes SSH key files and references, passwords, AWS keys and profiles, local folders, terminal settings, forwarding rules, logs and file contents. Never put passwords or keys in labels or folder names.

Restore lets you skip projects, map each target to an existing saved entry, or choose later. It skips projects with matching names. Local paths reset to home. Choose **Projects → Edit** to finish attaching connections imported in the same backup. Recreate tunnel rules separately. Review the folder and bucket before browsing a remapped target.

Restore shows a preview, adds connections with new local identifiers, and skips identical records. Changed entries may appear as separate connections. It never starts sessions. Review each address and authentication setting before connecting. Reattach SSH keys and enter credentials again as needed. SSH and AWS can use defaults configured on the destination Mac.

## Configure a build

This section is for the app maintainer. End users of a configured build do not need a Firebase project.

1. Open the [Firebase console](https://console.firebase.google.com/) and choose a dedicated Shurongo project. Use the Spark plan for a no-billing deployment. A zero balance can also appear on the paid plan. Check the [pricing plan](https://firebase.google.com/docs/projects/billing/firebase-pricing-plans). Shurongo does not include the Analytics SDK.
2. Under **Authentication → Sign-in method**, enable Email/Password and Google, select the support email and save. Enable email enumeration protection and enforce a suitable server-side password policy. Restrict sign-in quotas to an appropriate level.
3. Under **Project settings → General → Your apps**, register an Apple app with bundle ID `local.shurongo.workspace`. After enabling Google, download the updated [GoogleService-Info.plist](https://firebase.google.com/docs/auth/ios/google-signin). The build needs BUNDLE_ID, CLIENT_ID, REVERSED_CLIENT_ID, API_KEY and PROJECT_ID. Skip SDK installation. Do not provide an admin key, service account, web client secret or password.
4. Create a Standard Cloud Firestore database with ID (default) in production mode. Choose a region suitable for your users. On the dedicated project, publish [firestore.rules](../firestore.rules) in **Firestore Database → Rules**. Remove any permissive catch-all rules. If the database is shared, review existing rules before changing them. A broader matching allow rule can grant unintended access.
5. Keep the downloaded plist outside Git. Set SHURONGO_FIREBASE_PLIST to its absolute path for every build and release, or place it at build/GoogleService-Info.plist in the checkout being built. The app uses only public client configuration. Review [Firebase API key restrictions](https://firebase.google.com/docs/projects/api-keys), including the Identity Toolkit and Token Service APIs. Keep the key separate from non-Firebase services. The key identifies the project. Firestore rules control user access.

```bash
export SHURONGO_FIREBASE_PLIST="$HOME/Downloads/GoogleService-Info.plist"
bash build.sh
open build/Shurongo.app
```

Without the plist, the build offers local backups only. A malformed plist fails the build. The app uses Firebase Authentication REST, a Google authorization code with PKCE through the system authentication session and a Firebase ID token for Firestore. There is no separate Shurongo server.

## Before enabling a public release

- Run the offline test suite with bash test.sh. These tests use synthetic credentials and simulated API responses.
- Test production-mode rules with the Firebase Rules Playground or Emulator Suite on disposable data. For backups, deny anonymous, unverified and other-user reads and writes. The separate [pilot collection](Pilot.md) accepts limited writes from an opted-in anonymous client. Deny listing the collection. A verified user should be able to get and delete only their own document and write only the encrypted bytes field within the size limit.
- Try Google and email on signed builds, including cancellation, verification, reset and sign-out. Check a second account cannot see the first account’s backup. Review the stored document for a single ciphertext field. Confirm restore on a second Mac, wrong-password rejection and conflict handling when another client updates a backup.
- Review Google consent screen requirements and publish a privacy policy and account support contact before distribution. Signing out ends the local session. Deleting an online backup leaves the Firebase Authentication account intact.
