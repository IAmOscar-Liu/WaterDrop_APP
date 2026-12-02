# Versioned user consent — Flutter implementation

Date: 2026-12-02. Branch: `feat/user-consent-management`.

The App now consumes the versioned consent APIs and gates all authenticated business content until the backend reports that the current version has been accepted. The legacy `termsAcceptedAt` field has been removed from the account model and backend responses; only versioned acceptance authorizes access. The feature defaults to disabled for rollout. On 2026-12-02, local backend enforcement was explicitly enabled for testing (policy revision 2); Oscar Lo requires acceptance of the current version. Remote databases remain unchanged.

## APIs and identity

Flutter uses only `/api/user-consent/**` for consent. It reads `enforcementEnabled` and `requiresConsent` from status and submits its own acceptance. Changing global enforcement is a platform-admin management action under `/api/admin/**`; the App does not call that API and cannot toggle enforcement.

- Login retains its existing token/user shape and adds `data.user.consent`; profile adds `data.consent`.
- `GET /api/user-consent/status` checks the authenticated user's current requirement.
- `POST /api/user-consent/accept` submits only the displayed `versionId`, `documentSha256`, and `agreed: true`.
- `GET /api/user-consent/current` supports the read-only route.
- Mine's 用戶同意書 link opens the existing Flutter read-only route using `context.push`, so Back returns directly to 會員個人資訊 without a native-browser resume check flashing the consent gate. Viewing never submits an acceptance.
- Sign-in's public document link continues following the backend redirect to the current R2 document.
- The obsolete versionless `updateTermsAcceptedAt()` client mutation and Home-only null-timestamp prompt were removed.

`UserConsentController` owns the canonical state for the authenticated session. It consumes login metadata, checks missing metadata through status, and rechecks on foreground resume. Authentication transitions immediately invalidate earlier consent checks and block business traffic until the new account is established. Late status/acceptance results cannot affect another session. Parallel consent failures coalesce. A successful acceptance invalidates older in-flight status responses, so an older check cannot overwrite it.

## Global gate and navigation

The gate is applied inside `RootLayout`, before the matched business navigation subtree is mounted. It does not push another page or replace the route. Deep-link URLs, route extras, and pending notification taps remain intact and resume after agreement. Reading, loading, and retry states cannot be dismissed through back navigation. Refusal requires confirmation and uses the existing device-unregister/sign-out flow.

Dio blocks new business requests locally while consent is unresolved, but keeps login, own profile, consent endpoints, logout cleanup, and required system/reference content reachable. `403 CONSENT_REQUIRED` fetches fresh state and enters the gate without token refresh or replaying a failed mutation. Existing `401` refresh behavior is preserved.

Business preloads, device registration, notification/chat streams, and badge polling pause while gated. An SSE `403` with `CONSENT_REQUIRED` or `stream.reset` with `reason: consent_required` pauses the stream without refresh/reconnect loops. Streams restart explicitly when consent clears, retaining their replay checkpoint.

## Document reading and acceptance

- The agreement uses the exact immutable R2 URL from the status response.
- Navigation remains pinned to that document's HTTPS origin/path/query; fragments are allowed. External user links open outside the consent WebView and cannot change the displayed agreement.
- No App bearer token is sent to R2. Camera/microphone permissions are denied.
- A per-load reading observer is registered before navigation and installed on load completion. New HTML does not need the old embedded callback script. Only a callback matching the current load can enable Agree.
- Failed loading, retry, a new version, or a new session resets reading progress. Agree is disabled until reading completes and while submitting.
- `409 CONSENT_VERSION_CHANGED` reloads current metadata, displays an update notice, and requires reading the new version.
- A successful response can itself require a newer version if publication raced the acceptance; the gate stays closed in that case.
- The shared recoverable WebView gained optional load/navigation/error hooks; existing callers retain their previous defaults.

## Validation

Use the repository-pinned SDK from `.fvm/flutter_sdk` (Flutter 3.38.1). No new dependencies were introduced. The pre-existing version-number edit in `pubspec.yaml` was preserved.

```bash
.fvm/flutter_sdk/bin/flutter analyze --no-pub
.fvm/flutter_sdk/bin/flutter test --no-pub test/consent
.fvm/flutter_sdk/bin/flutter test --no-pub
```

Validation completed: full suite **487 passed, 2 skipped**, including **19 consent tests**. Targeted analysis of the changed consent/session/router/WebView code reports no issues. Project-wide analysis reports 42 pre-existing findings in unchanged files (including one unused field warning); those were not changed by this feature. `git diff --check` passes.

Consent tests cover state parsing, document navigation constraints, stale checks, session transitions, repeated Agree, acceptance/status races, version conflicts, fail-closed retry, reading-state resets, refusal confirmation, lifecycle checks, deep-link preservation, HTTP/SSE consent errors, and existing auth-refresh behavior. Regression tests also cover notification taps and other recoverable views. Native Android/iOS WebView scrolling/navigation and the final sign-in/accept/resume flow still require a device smoke test; platform WebViews are replaced by injected document content in widget tests.

## Rollout

The backend counterpart is `/Users/oscar/Desktop/my_code/drizzle/waterdrop-server` on the same feature branch. Only its local DB was migrated and initialized in this work. Its R2 uploads are ready in the existing dev/staging buckets, but development/staging databases are still pending rollout.

For local verification, use the existing non-release `API_BASE_URL` override to point at the locally migrated API. An older backend without the new status API cannot satisfy the versioned consent check; failure remains gated rather than silently reverting to versionless agreement. Deploy/migrate the new backend before distributing this client, then verify the new client before enabling enforcement.

## Consent screen regression fixes

The title/version caption and footer now use explicit contrasting text, enabled/disabled button colors, and visible outlines on the existing dark background. Widget tests check a minimum text contrast ratio of 4.5:1.

The plugin constructs distinct Dart controller wrappers for creation and load callbacks. Load tracking now compares the underlying platform controller, allowing the reading observer to install on iOS. A native-scroll callback also checks the document bottom in DOM coordinates as a fallback, while retaining version, URL, and load guards. Regression tests exercise distinct wrappers, observer completion, scroll fallback, short documents and retired-controller rejection. No R2 document or consent version was changed. Hot restart the App to recreate an already-open WebView before retesting.

## Text/CSS-only consent documents

The duplicate title/version instruction above the WebView was removed. Flutter injects all reading-completion JavaScript, including its observer and DOM scroll-position fallback; uploaded consent HTML no longer contains scripts. The backend rejects script tags, inline event handlers and javascript: URLs in new uploads. Existing published objects are retained and clean documents use new immutable version IDs/hashes. Older Apps that depend on an HTML-embedded callback must be updated before they can use script-free versions.

## Legacy timestamp removal

`AccountInfo` no longer declares, parses or copies `termsAcceptedAt`. The backend drops `users.terms_accepted_at` locally and no longer updates the user row on acceptance; all evidence stays in `user_consent_acceptances`. `POST /api/auth/terms-accepted-at` is removed (404). The App already uses the versioned endpoint and needs no request-flow change. Existing tokens remain usable because consent is evaluated from the database rather than legacy token fields. Remote DB migration remains a separate deployment step.

## Resume checks without a consent-page flash

On App resume, a session previously cleared by the server is revalidated with the current page still mounted and visible, preserving local UI state and drafts. Interaction is temporarily absorbed while `blocksAccess` remains true; authenticated business requests and sync transports retain their existing pause behavior. A successful unchanged check restores interaction without a route transition.

Unknown sessions, explicit `CONSENT_REQUIRED` signals, check failures, and newly required versions continue to show the consent gate. Only a pending check against a previously cleared status suppresses the temporary consent-page UI. This changes Flutter presentation only; backend enforcement and database state are unchanged.
