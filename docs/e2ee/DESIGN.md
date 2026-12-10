# End-to-end encryption (E2EE) — design

Goal: the content of a firm's cases, hearings, tasks and accounts is readable
only on the devices of that firm's members. Supabase (and anyone with the
dashboard or the service-role key) stores ciphertext.

Status: in progress. Decisions taken with the owner on 2026-12-08:

| Topic | Decision |
|---|---|
| Unlock on a new device | The **login password** (email + password is the only sign-in; changed 2026-12-09, see §2a) + firm **recovery key** |
| Rollout | **Mandatory on update**, guarded by a remote kill switch and a per-firm, resumable, verified migration |
| Server case search | **HMAC trigram search tokens** |
| Files in storage | **Later phase** — this rollout covers database rows only |

## 1. Threat model

Protects against: the app owner, Avdok staff, a leaked service-role key, a
database dump or backup, Supabase itself.

Does not protect against: a compromised member device (it holds plaintext in
its local Drift database and the unlocked key), a malicious app update, or
metadata (row counts, timestamps, the plaintext skeleton below).

## 2. Keys

| Key | What it is | Where it lives |
|---|---|---|
| Firm key `FK_v` | 32 random bytes, one per firm and key version | Never in plaintext on the server |
| Data key | `HKDF(FK_v, "avdok/data/v1")` | Derived on device |
| Search key | `HKDF(FK_v, "avdok/search/v1")` | Derived on device |
| User keypair | X25519, one per user (not per device) | Public half in `e2ee_user_keys`; private half there too, AES-GCM-wrapped by the login password's `encKey` (`kdf = {"alg":"login-v1"}`, §2a) |
| Member share | `FK_v` sealed to a member's public key (ephemeral X25519 + HKDF + AES-GCM) | `e2ee_key_shares` |
| Recovery key | 128 random bits shown once as 26 base32 characters | Wraps `FK_v` in `e2ee_recovery` |

Unlocked keys are kept on the device (secure storage where available). The
device already holds the decrypted data in Drift, so this adds no exposure.
Logout wipes them.

## 2a. Login password (2026-12-09)

Email + password is the only way to sign in (Google, Apple and email-code
sign-in were removed from the app and turned off in Supabase Auth). The
password never leaves the device (`lib/services/e2ee/e2ee_login_kdf.dart`,
pure Dart):

```
master      = Argon2id(password, salt = sha256("avdok/login/v1|" + email)[0:16],
                       m = 19456 KiB, t = 2, p = 1)        -- fixed for good
loginSecret = "av1." + hex(HKDF(master, "avdok/login-auth/v1"))   -- 68 chars
encKey      = HKDF(master, "avdok/login-enc/v1")                  -- 32 bytes
```

* Supabase Auth receives `loginSecret` as the account password (stores its
  bcrypt). The server cannot derive `encKey` from it.
* `encKey` wraps the user's private key. It is kept on the device after the
  password is typed (`e2ee.v1.login.<email>`) and wiped on logout, like the
  unlocked keys, so keys are created / opened without asking again.
* Changing the password (first sign-in or Settings → Account → Change
  Password): `updateUser(password: newSecret)` then the private key is
  re-wrapped with the new `encKey`; shares stay valid. A failed re-wrap is
  retried on the next check (`e2ee.v1.rewrap.<uid>`).
* Starting password: every account that existed on 2026-12-09, and every
  account an admin creates (`create_user`, the app sends
  `derive(email, "12345678").loginSecret`), starts with `12345678` and
  `user_metadata.must_change_password = true`. The app shows a
  non-dismissable "Choose your password" screen first; nothing syncs until
  it is done. All sessions were deleted at the switch (everyone signed out).
  `tools/default_login_secrets.dart` prints the SQL for such a reset.
* Sign-up: email + password → 6-digit confirmation code (`OtpType.signup`).
* Forgot password (sign-in screen): email → 6-digit code
  (`resetPasswordForEmail`, recovery email template with `{{ .Token }}`) →
  code + new password → `verifyOTP(recovery)` + `updateUser`. The new
  password's `encKey` cannot open the old private key, which
  `E2eeSession.check` sees (`ensureKeyPair` → `notOpened`):
  * no access yet / firm not secured / a member → new key pair at once; the
    member waits for approval (admins pushed + emailed);
  * an admin who had access → "Restore access" screen: recovery key (pick
    the downloaded .txt or type it) restores the firm key under the new
    password; or, if another approved admin exists, ask them to approve;
    the only admin without the recovery key cannot get the data back.
  A user still signed in somewhere uses Settings → Change password instead
  (no reset, nothing lost).
* Admin creating an account picks the starting password (default
  `12345678`, or a custom one); `must_change_password` is always set.
  `firm_login_status()` (admins, own firm) feeds the "Has not signed in
  yet" / "Starting password not changed yet" tag on the employee.

## 3. Ciphertext format

**One ciphertext per column** (2026-12-09, owner's decision; migrations
`20261209230000_e2ee_per_column.sql`, then
`20261209235000_e2ee_drop_format1.sql` once every firm was converted).

Each encrypted column holds
`e2.<keyVersion>.<base64url(nonce‖ciphertext‖tag)>` (server test:
`app.e2ee_is_cipher`, regex `^e2\.[0-9]+\.[A-Za-z0-9_-]{38,}$`; app:
`E2eeRows.isCipher`).

* AES-256-GCM, 12-byte random nonce, 16-byte tag.
* Plaintext = UTF-8 JSON of the one value (types kept: numbers, lists,
  maps, ISO strings). A field cleared by a save is an encrypted JSON
  `null`.
* AAD = `avdok/col|<table>|<row id>|<column>|<firm id>|<keyVersion>`: a
  value copied to another column, row, table or firm fails to decrypt.
* A save sends only the columns it changes (`apply_sync_batch` sets only the
  keys present), so two people editing different fields of one record keep
  both edits. A case save that changes a searchable field (case number, CNR,
  diary no, applicant, respondent) also sends the row's new `search_tokens`,
  computed from the saved fields over the device's copy.
* The four encrypted columns that were not text (cases.case_filling_date,
  cases.decision_date, invoice.tds_percentage, expenses.expence_amount) are
  `jsonb`: ciphertext as a JSON string; plaintext firms read the same JSON
  values as before (numbers stay numbers, dates the same ISO strings), so
  older app versions there keep working. The recurring-expense cron writes
  `to_jsonb(reh.recuring_amount)` (changed by the same migration).
* Realtime: Postgres leaves large unchanged values out of change events; a
  record missing an encrypted column is re-read in full before it is
  stored (`E2eeSync.isIncompleteRecord`).

**History:** until 2026-12-09 all sensitive columns of a row were kept in
one `enc` value (`e1.` format). Every firm was converted with an admin
"Update encryption" step; the `enc` column, the conversion prompt and all
code reading `e1.` values were then removed (20261209235000). Keys
wrapped by a separate "data passphrase" (before the login password
protected them) are gone too: only `login-v1` keys exist.

## 4. What is encrypted / what stays plaintext

The plaintext skeleton is what server functions, cron jobs, RLS, plan limits,
FY retention and partial sync need. Everything else of these tables is
encrypted, each column on its own (format 2). Checked 2026-12-09: no
database function, view, trigger, cron job or edge function reads an
encrypted column except the plaintext-only case search (`p_query`, unused
by encrypted firms) and the recurring-expense cron (writes, see §3); storage
usage reads storage.objects; firm deletion finds encrypted firms' files by
the firm tag on each object.

| Table | Plaintext skeleton (unchanged) | Encrypted (one ciphertext per column) |
|---|---|---|
| cases | id, firm_id, created_at, updated_at, row_deleted, case_status, applicant/respondent advocate ids, applicant/respondent client ids, final_order_judgement_file(+_size) | everything else (numbers, CNR, diary, parties, addresses, contacts, court, judge, FIR, logs…) |
| hearing_date | id, firm_id, case_id, date, assigned_to, created/updated_at, row_deleted | summary, hearing_mode |
| tasks | id, firm_id, case_id, pending, due_date, task_created_by, task_priority, task_type, created/updated_at, row_deleted | task_details |
| assigned_task | id, firm_id, task_id, assigned_to, pending, submitted, redo, dates, row_deleted | submission_message, redo_reason, logs |
| invoice | id, firm_id, client_id, invoice_number, invoice_date, sale_type, show_pan_number, **grand_total, receipt_amount** (server computes client balance / receipt amounts), created/updated_at, row_deleted | items, tds_percentage, bank_details, file_number, sourcing person, loan account, customer phone, subject |
| receipt_payment | id, firm_id, client_id, payment_number, payment_date, transaction_type, **payment_amount, per_invoice_payment** (server computes), created/updated_at, row_deleted | summary |
| expenses | id, firm_id, expence_number, date, purchase_type, transaction_type, recurring_expense_header_id, expence_file_url(+_size), **payment_amount, credit_payment_history** (server computes the credit paid amount), created/updated_at, row_deleted | expence_details, expence_amount, transaction_id, upi_app (cron-made recurring expenses are plaintext until an app saves them) |
| recurring_expense_header | everything (the daily cron reads it to create the expenses) | — |
| global_approval | everything except → (denied_reason stays: the server writes it on termination) | description, new_data, old_data |
| logs | everything except → | description, error_message |

The authoritative list is `lib/services/e2ee/e2ee_fields.dart`.

## 5. Server case search

`cases.search_tokens text[]` (GIN index) = truncated
`HMAC(searchKey, trigram)` of the normalised case number, CNR, diary number
and party names. A query is split the same way and matched with `@>`; the app
re-filters the returned cases locally (as today). Queries shorter than three
characters search the device only.

## 6. Members

* **Admin's own new device:** log in with the password → private key →
  share → firm key. No approval needed, nothing more to type.
* **Member joins / existing member's first launch on the new version:** the
  device creates a keypair and uploads the public key, and waits. The
  waiting screen lists who may approve them (admins, and members with the
  "Login Approval" permission above them in the designation tree
  (`reports_to`, uuid[]: through any of a designation's parents; migration
  `20261210150000`), who are approved themselves); the member picks ONE, who
  alone gets the push + email ("Resend request" once per 5 min, "Send to
  someone else"). The approver confirms with their own login password;
  their device seals the firm key to the member. Admins are approved by
  admins only. Server rules: migrations `20261209200000` (permission,
  `app.e2ee_can_approve`, `e2ee_approval_requests`, `e2ee_my_approvers`,
  share insert policy, broadcast trigger dropped), `210000` (photo +
  designation in the lists), `220000` (approvers may read the shares they
  may write: needed by insert-on-conflict-do-nothing); tests
  `supabase/tests/e2ee/80_login_approvers.sql`. No safety codes (owner's decision, 2026-12-09): approval
  trusts the server-held public key, so it does not stop someone with
  server access, or with the member's password, from being approved if
  the admin approves them.
* **Member removed:** share deleted, firm key rotated (new version), rows
  re-encrypted lazily on next write and by a background pass.

## 7. Migration (per firm, mandatory)

1. `firms.e2ee_state`: `off` → `migrating` → `on`.
2. Admin signs in (choosing their password first if it is the starting
   one) → the "Secure your data" wizard starts by itself: keys from the
   password, firm key, encryption with progress, then the recovery key,
   which must be **downloaded** (a .txt file) before Continue is enabled.
   Only then does the first download (initial sync) run. If the app closes
   before the download, a new recovery key is made and shown next time.
3. State `migrating`: the guard trigger rejects plaintext writes to sensitive
   columns from old app versions.
4. Device pages through every row of every encrypted table (all rows, not the
   partial-sync scope) that still has plaintext in an encrypted column and
   writes one ciphertext per column. Resumes after a
   crash or lost connection (what is left is always asked from the server).
5. `e2ee_set_state('on')` refuses until `e2ee_firm_unencrypted_rows()` is 0
   (no sensitive plaintext left) → state `on`.

Server functions: `e2ee_rows_to_migrate(table, after, limit)` pages the rows
still to do; `e2ee_migrate_rows(table, rows)` (admin, firm migrating or on)
takes `[{id, updated_at_was, cols: {column: ciphertext}, search_tokens}]`,
skips a row whose `updated_at` changed since it was read (met again on the
next pass), never replaces a column that already holds ciphertext and
accepts only ciphertext of registered columns. The same engine runs
quietly once per admin session for plaintext rows the recurring-expense
cron wrote (`encryptLeftoverRows`).

Rollback before step 5: rows still carry plaintext, so the firm can return to
`off`. After step 5 there is no server-side rollback (by design).

Plaintext lingers in Supabase backups / PITR until they expire.

## 8. Server changes

* Guard trigger on every encrypted table: when the firm is `migrating`/`on`,
  an app user setting a sensitive column to anything but ciphertext (null
  and an empty JSON list/object pass) → `e2ee_plaintext_rejected` ("Please
  update Avdok"). Server jobs (no signed-in user) are let through.
* Everything the server computed or sent before stays on the server,
  unchanged: client balance, invoice receipt amounts, credit-expense paid
  amount, the recurring-expense cron and every notification (app-sent ones
  keep their names; they are not encrypted). The columns these read stay
  plaintext (see §4); no server function was modified.
* Recurring expenses: the cron creates them for every firm in plaintext from
  the plaintext headers (a server job, let through by the guard). When the
  app saves such an expense its saved fields are encrypted, and an admin's
  app encrypts the rest quietly (`encryptLeftoverRows`).
* `search_case_ids` uses `search_tokens` for encrypted firms.
* `e2ee_rollout` kill switch (`paused` by default). `on`: every admin is
  shown the mandatory "Secure your data" wizard. Firms already migrating or
  on are not affected by it.

## 8a. App flow

* Every sync first runs `E2eeSession.check` (before any wipe, subscription
  or download). An encrypted firm on a device without the key: nothing is
  pulled (the watermark stays), the overlay asks for the login password /
  shows "Waiting for approval", and the sync resumes after unlock. The
  starting-password screen and an admin's mandatory securing also hold the
  sync back; it runs (in full after sign-in) once they are done.
* Screens (`lib/all_pages_and_component_tree/Encryption/`): choose your
  password (starting password), unlock with the password (recovery key for
  admins, or reset + re-approval), waiting for approval (choose one approver;
  polls every 20 s; "Resend request", once per 5 min), the admin wizard (automatic; encryption progress; mandatory
  recovery key download; resumable), and Settings → Account (no separate
  Encryption tab): Change Password (everyone; Change Email and Delete
  Account admins only, except Delete Account stays for members on
  Android / iOS for the store rules), then ACCOUNT RECOVERY (admins only:
  status, new recovery key: the admin's login password is verified first,
  then mandatory download) and MEMBER APPROVALS (admins, and members with
  the permission: photo, designation, "approved by", whom they asked). Approving asks for the admin's
  login password (`E2eePassword.verify`) and then seals the shares. A tap
  on the approval notification (or the pop-up / banner) opens the approve
  dialog directly (`E2eeAccountActions.openPendingApprovals`; a list when
  several wait).
  `e2ee_account_sections.dart`.
* Asking: the app calls the `e2ee-approval-email` edge function with the
  member's own session (`{request: approver}` / `{resend: true}`); it
  checks the approver with `e2ee_check_approver` (service role only),
  stores the request and pushes + emails that approver only, once per
  5-minute window per approver (`subscription_email_log`).
  Open admin / approver apps poll every minute (and on any foreground push) and show
  an "Approval needed" pop-up once per member, only when no PIN lock or
  encryption screen covers the app; admins also see a banner.
* A save refused because the firm turned encryption on meanwhile triggers
  a sync (state refresh) and asks the user to save again.
* Logout forgets every key on the device.

Unchanged and verified compatible: hearing reminders, appointment and birthday
notifications, plan limits and usage, FY retention, invoice/expense/payment
numbering, sync RPCs, realtime, notification delivery, cleanup crons.

## 9. Files (Supabase Storage `avdok-files`)

* Format: `AVDKE1` + key version (4 bytes) + AES-256-GCM (nonce, ciphertext,
  tag) under the firm data key of that version, AAD
  `avdok|file|<firmId>|<version>` (`lib/services/e2ee/e2ee_files.dart`).
  Bytes without the marker are plain (older) files and pass through, so
  nothing breaks for files from before encryption.
* Upload (`SupabaseStorageService.uploadFile`): encrypted when the firm is
  `migrating`/`on` (refused, never plaintext, when the key is not on the
  device); content type `application/octet-stream`; object metadata
  `e2ee = '1'` (the firm stamp trigger keeps `firm_id` next to it).
* Read: every reader goes through `downloadBytes` / `readBytes` (decrypt):
  the image cache (avatars, logos, signatures, image previews), the PDF
  generators (via the image cache, so logos also work offline), the PDF
  viewer and inline PDF frames (shown from decrypted bytes / blob URLs, not
  signed URLs), downloads (native file / web blob). Signed URLs serve stored
  bytes and must not be used for file contents.
* Existing files: the securing wizard encrypts them in place (same object
  keys, so every stored reference stays valid) after the rows:
  `e2ee_files_to_migrate(after, limit)` lists the firm's unmarked files
  (admins); `e2ee_firm_unencrypted_rows()` counts them too, so the firm only
  turns `on` when every row and file is encrypted.
* Server functions never read file contents (cleanup / account deletion only
  delete), so nothing on the server changes behaviour.
* Old app versions see encrypted files as broken images/PDFs: part of the
  mandatory update.

## 10. App audit (2026-12-09)

Checked: every direct Supabase read/write of the 9 tables, every RPC and
edge function, every trigger and cron job, every stored-file reader.

Fine as is: hearing reminders (ids and dates only), plan limits, balances,
receipt amounts, credit payments, FY retention, termination auto-deny,
partial-sync download (`to_jsonb(t)` carries the encrypted columns), task mirror, case
import duplicate check (`serverColumns` decrypts), approvals and log views
(decrypt), account/firm deletion FKs (cascade), bucket (no MIME limit).

Fixed:
* Nightly orphan cleanup (`find_orphan_storage_objects`) would delete files
  linked only from encrypted data (a pending approval's attachment): it now
  skips encrypted firms and encrypted files (`20261209140000`).
* Securing a firm at its storage limit could never finish (the in-place
  re-save hit the upload limit): replacing an existing firm file with its
  encrypted version is allowed past the limit (`20261209140000`).
* `delete_firm_all` also deletes every object stamped with the firm
  (`firm_object_keys`): encrypted approvals can't be scanned for links.
* The mandatory wizard waits for an active plan (the server refuses writes of
  an expired / no-plan firm, and the wizard would hide the renew screen);
  it opens by itself once the plan is active.
* Photos/logos requested while the device is still locked wait for the key
  instead of staying blank.
* Approval history (logs view) keeps approver / denial details for
  encrypted firms.
* Case import refused by a just-encrypted firm says so and the device
  catches up.

Known limits: two devices editing the SAME field at once - the later save
wins (as before encryption). Different fields are merged. The database
shows which encrypted fields a row has set only where a
save or the migration left them NULL (never written); values and their
content stay unreadable, their length is visible.
Files of encrypted firms are not orphan-cleaned (still deleted explicitly).
