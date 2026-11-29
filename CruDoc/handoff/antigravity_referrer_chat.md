# CruDoc: referrer chat, now with Block and Report

Updated 2026-11-29. This file is the whole brief: you need no other context.

## ▶ DO NOW

Do **Tasks 8, 9, 10, 11, 12, 13**, then **Task 14** (tests and pictures, last), run the **Checks**, then **stop at GATE 2** and report.

## Done already (do not redo, do not revert)

Tasks 1 to 7 are built and reviewed: referrers open as a chat (`referrer_thread.dart`, `referrer_thread_view.dart`, `referrer_chat.dart`), 150-character messages, read ticks, `sendMessage` and `markRead` in `functions\src\referrals.ts`, `referrer_chats` rules.

The review changed your code on purpose. Keep all of it: `ValueKey` on the PC chat; a new message id when the text changed; no mark-read while the route is covered; `SafeArea` around the chat; bubble colours `track` (mine) and `surface` + `cardBorder` (theirs); `c.hairline` is **transparent**, so use `c.separator` or `c.cardBorder` for visible lines; `DashFormat.time`; paste is cut to 150; `referrer_chats` rules have separate `get` and `list`.

## What the owner wants now

A doctor can **Block** a referrer, and can **Report** one. A report makes one **compressed file with all the messages and everything exchanged** between the two, and sends it to CruDoc's Super Admin to verify.

## Rules

- Two repos, side by side: `C:\Soham\Kamachya_Goshti\Svayatta_CruDoc` (paths below start at `CruDoc\`) and `C:\Soham\Kamachya_Goshti\CrudocSuper-admin` (the Super Admin web app; paths marked **SA**). It uses `..\Svayatta_CruDoc\crudoc_shared`.
- **Never** run `git commit`, `stash`, `checkout`, `restore`, `reset` or `clean` in either repo.
- **Other work is going on in `CruDoc` at the same time** (document scanning and OCR). Do not touch `lib\features\scan\`, `functions\src\scan-extract.ts` or its test, `android\`, `ios\`, `windows\`. In `functions\package.json` and `functions\src\index.ts` keep every uncommitted line that is already there. If analyze or `tsc` fails only in those files, report it and carry on.
- SA `analysis_options.yaml` has an uncommitted change: leave it.
- Server changes are only those listed. No deploy. The only new packages allowed: `archiver` and `@types/archiver` in `CruDoc\functions`, and `url_launcher` in SA if nothing there can open a link.
- UI: follow `CruDoc\.claude\rules\crudoc-ui.md`. Plain words, minimal forms, no extra explanations beyond the exact sentences given here. One filled button per region. No red (it is only for patient safety and the existing "Declined").
- Reported and blocked people are **never told** that they were reported or blocked.
- Never put message text, patient details or report notes in a push or a log.
- How to work: write all tasks first, then run all Checks once at the end. One `flutter test` at a time. If a step says stop, skip that part, note it, carry on. Only the GATE line stops the run.

## Task 8. Server: block

New file `functions\src\referrer-safety.ts` (keep `referrals.ts` changes small), wired into `referralNetwork`.

- Doc `referrer_blocks/{blockerUid}_{blockedUid}`: `{blockerUid, blockedUid, createdAt}`.
- Action `setBlock {uid, blocked}`: signed in, `uid` not self, `blocked` a boolean. Allowed only when the two are **connected**: a referrer request either way, a referral share either way, or a chat. (Unblocking is always allowed.) On block, a **pending** request between them becomes `declined`. Unblock only deletes the doc. Write `access_logs` (`referrer.block` / `referrer.unblock`).
- One helper `blockState(a, b)` used everywhere below:

| Action by the caller | Caller blocked them | They blocked the caller |
|---|---|---|
| `sendMessage` | refuse "Unblock them to send a message." | refuse "This message couldn't be sent." |
| `send` (new referral) | refuse "Unblock them first." | refuse "This doctor isn't accepting referrals from you." |
| `requestReferrer` / `askReferrer` | refuse "Unblock them first." | refuse "That request couldn't be sent." |
| `update` step `reply`, or `complete` with reply text | allowed | refuse "Your reply couldn't be sent." |
| `update` other steps (accept, seen, complete without text, decline, withdraw) | allowed, so patient care continues | allowed, **no push** to the blocker |
| `markRead` | succeed without writing | allowed |

- `askReferrer` is also called from inside `send`: it must not create anything or push when either has blocked.

`firestore.rules`:

```
match /referrer_blocks/{blockId} {
  allow get: if isAuthenticated()
    && (resource == null || request.auth.uid == resource.data.blockerUid);
  allow list: if isAuthenticated() && resource.data.blockerUid == request.auth.uid;
  allow write: if false;
}

match /referrer_reports/{reportId} {
  allow read: if isSuperAdmin();
  allow write: if false;
}
```

## Task 9. Server: report

Action `report {uid, reason, note, reportId, block}`.

- Checks: signed in; `uid` not self; connected (as in `setBlock`); `reason` is one of `spam`, `abuse`, `patient_info`, `impersonation`, `other`; `note` at most 500 characters; `reportId` matches `^[A-Za-z0-9_-]{10,64}$`; `block` boolean.
- A repeat of the same `reportId` by the same reporter returns success and does nothing more. If an `open` report by this reporter about this person exists: `already-exists` "You've already reported them. We're looking at it." Rate limit with `spend`: 5 a day.
- Build **one zip** with `archiver`, streamed into Storage `referrer_reports/{reportId}.zip` (never hold attachments in memory):

| In the zip | Content |
|---|---|
| `summary.txt` | readable: who reported whom, CruDoc IDs, reason, note, date, then one timeline of everything in time order |
| `data.json` | reporter and reported (uid, CruDoc ID, name, specialty, clinic, city); referrer requests both ways; block state |
| `chat.json` | **every** message (not just 100), decrypted, with sender and time, and `readAt` |
| `referrals/<shareId>/referral.json` | every `referral_shares` doc between the two, both directions, all text decrypted (including patient fields and history notes) |
| `referrals/<shareId>/files/…` | each attached file that still exists |
| `manifest.json` | each file's name, size and SHA-256; anything left out and why |

- Attachments: stop adding after 200 MB in total; list the rest in the manifest. A missing file is listed, not an error. Use the file names through `cleanFileName` so nothing can escape its folder.
- Only data between **these two** accounts. Nothing from either clinic's own records.
- After the upload finishes, write `referrer_reports/{reportId}`: `{reporterUid, reporterName, reporterCrudocId, reportedUid, reportedName, reportedCrudocId, reason, status: "open", createdAt, expiresAt (180 days), zipPath, zipSha256, zipSize, messageCount, referralCount, fileCount}`. **No note, no message or patient text** in this doc. If anything fails, delete the partial zip, write no doc, return an error.
- Then apply the block if `block` is true. Write `access_logs` (`referrer.report`). No push to anyone.
- Give `referralNetwork` `memory: "512MiB"` and `timeoutSeconds: 120`; keep its other options.

Super Admin actions in the same callable, both requiring `token.role === "superAdmin" && token.isTwoFAVerified === true`:

- `reportDownload {reportId}`: a signed URL valid 10 minutes, downloading as `report-<reportId>.zip`; `access_logs` (`report.download`) every time.
- `reportResolve {reportId, outcome: "valid" | "dismissed", note}`: only from `open`; sets `status`, `resolvedAt`, `resolvedBy`, `resolution` (note, at most 500); `access_logs` (`report.resolve`). Nothing else happens to either account.

Do **not** change `storage.rules`: its default deny already keeps `referrer_reports/` closed to clients. Confirm that in your report.

## Task 10. Server tests

In `functions\test\referrals.test.js` (or `referrer-safety.test.js`, added to `package.json`): every row of the block table; only the blocker can unblock their own block; not connected is refused; pending request declined on block; report contents (all messages beyond 100, both directions of referrals, decrypted text, files, manifest hashes, nothing from a third doctor); the report doc holds no free text; duplicate and daily limits; failure leaves no doc and no zip; download and resolve refused without Super Admin claims. Extend the fakes (storage streams) as needed.

## Task 11. App: block and report

In `lib\features\dental\referrals\` (new `referrer_safety.dart` for providers, API and dialogs):

- Stream of **my** blocks (`where('blockerUid', isEqualTo: uid)`); empty when signed out or demo mode.
- **Chat header:** a "more" button (`CruIcons.more`) for CruDoc doctors with "Report" and "Block" or "Unblock". Nothing for people not on CruDoc.
- **Requests rows** at the top of the list: the same "more" button.
- **Block** confirms with `confirmDental`: title "Block Dr. X?", body "They can't message you or send you new referrals.", action "Block". Unblock needs no confirm.
- When I blocked them: the bottom bar shows only "You blocked Dr. X" and an "Unblock" capsule; no "+" and no "Ask to connect". The list row shows a grey "Blocked" pill and no unread dot or amber count.
- **Report dialog** (`CruFormDialog`, title "Report Dr. X", submit "Send report"):
  - Reason, one tap: "Spam", "Abusive or harassing", "Shares wrong patient information", "Pretending to be someone else", "Other". Required.
  - "Add a note" (optional, 500).
  - Checkbox "Also block them", on by default (hidden if already blocked).
  - A required checkbox, off by default, with exactly: "CruDoc's team will receive all messages, referrals and files between you and Dr. X, including patient details."
  - While sending, the button shows it is busy and the dialog can't be submitted twice. The same `reportId` is reused on retry. Building the file can take a while: make sure this call waits up to 120 seconds (check `CallableClient`'s timeout; do not change it for other calls). Success: toast "Report sent. We'll look at it." Failure: stay open, show the server's message.

## Task 12. App: people you can't otherwise reach

If I have a chat with, or have blocked, a CruDoc doctor who is **not** in my saved contacts (for example after removing them), the list must still show them, so I can open, block, report or unblock. Build a contact in memory (id `chat:<uid>`, name and details from the referrer request) in `referrer_thread.dart`. It is never saved by itself, and `_prune` must never try to delete it. Add a case to `referrer_thread_test.dart`.

## Task 13. Super Admin: Reports page (SA repo)

- New `SuperAdminTab.reports`, label "Reports", registered the same way as Support Desk in `lib\providers\ui_provider.dart` and `lib\screens\main_shell.dart` (with an open-count badge). Follow `support_ticket_provider.dart` and `support_screen.dart` for structure and style.
- Live list from `referrer_reports`, newest first, limit 100, filter Open / Closed. Each row: reported doctor and CruDoc ID, reporter and CruDoc ID, reason, date, counts (messages, referrals, files), size, status.
- "Download file" calls `referralNetwork` `reportDownload` (region `asia-south1`) and opens the URL.
- "Mark valid" and "Dismiss", each with an optional note, call `reportResolve`. Confirm first.
- Loading, empty ("No reports") and error states. No made-up rows.

## Task 14. Tests and pictures (do last)

Extend `test\tool\referrer_chat_render_test.dart`: chat header menu, blocked bottom bar, blocked list row, report dialog (empty, filled, sending, error) at 390×844 and 1280×800, dark and light. Open every new PNG, fix overflow, unreadable text and anything a first-time user would not understand. In light mode check that every box and line is actually visible.

## Checks

1. `flutter test test/features/dental/referrer_thread_test.dart`
2. `flutter test test/tool/referrer_chat_render_test.dart`
3. `flutter test test/features/radiology`
4. `flutter analyze` on files you touched in both repos: no new issues.
5. In `CruDoc\functions`: `npm run lint`, `npm run build`, `node test/referrals.test.js` (and the new test file).
6. In the SA repo: `flutter build web --release` succeeds. **Do not deploy it.**

## GATE 2: stop and report

Files changed in both repos, the full `firestore.rules` diff, the list of files in one test zip, PNG paths, what you fixed after looking, anything skipped, and each Check's real output.

## Known limits (do not fix now)

- A report covers only what passed between the two accounts through CruDoc, not clinic records, scans or Wi-Fi file sharing, and blocking does not stop Wi-Fi file offers.
- "Mark valid" does not suspend anyone; Super Admin does that from the doctor's account.
- Super Admin is not emailed; new reports show as a badge in the console.
- Messages are kept: no delete or expiry, and account deletion does not remove them.

## Owner steps (not for Antigravity)

After Claude's review:
1. Deploy `referralNetwork` and the Firestore rules (a functions deploy may fail until the secrets for scan reading and ABDM exist), then the Super Admin web app.
2. Add a Storage lifecycle rule deleting `referrer_reports/` files after 180 days, and a Firestore TTL policy on `referrer_reports.expiresAt`.
3. Mention report sharing in the privacy policy.
4. Test with two doctor accounts and the Super Admin sign-in.
