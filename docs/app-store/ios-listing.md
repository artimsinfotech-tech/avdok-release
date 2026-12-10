# Avdok – iOS App Store listing (ready to paste)

App Store Connect → My Apps → Avdok → iOS App → version page.
Bundle ID `com.avdok.artimsinfotech` · Version in pubspec `0.3.25+50` · Min iOS 15.0 · Team `NLMW2CZST7`.
Items marked **TODO** need a value only the owner has. Nothing below invents credentials.

## App Information

| Field | Value |
|---|---|
| Name (30 max) | `Avdok: Law Firm Manager` |
| Subtitle (30 max) | `Cases, hearings and invoices` |
| Primary category | Business |
| Secondary category | Productivity |
| Content rights | Does not contain third-party content |
| Age rating | 4+ (answer **None** to every question; no web browsing, no user-generated content shared publicly, no gambling) |
| Privacy Policy URL | https://avdok.com/privacy-policy |
| Terms of Use (EULA) | Standard Apple EULA, or add https://avdok.com/terms-and-conditions in the description |

## Version page

**Promotional text (170 max, editable any time)**
`Run your law practice from your phone: track every case and hearing, bill clients, manage your team, and keep it all private with end-to-end encryption.`

**Keywords (100 max, comma-separated, no spaces)**
`advocate,lawyer,legal,court,case,hearing,diary,GST,invoice,billing,clients,attendance,payroll`

**Support URL** https://avdok.com
**Marketing URL** https://avdok.com
**Copyright** `2026 Artim's Infotech`
**What's New** (use for this version)
```
• End-to-end encryption: your cases, clients, invoices and files are encrypted on your device before they are stored.
• Sign in with your email and password; Face ID lock keeps the app private.
• Faster sync for large firms.
• Reports, invoices and attendance improvements and bug fixes.
```

**Description (4000 max)**
```
Avdok is the practice-management app for advocates, law firms and legal teams. Keep every case, hearing, client, task, invoice and team member in one place, on your phone and on your desktop.

CASES AND HEARINGS
• Create cases with court, bench, case type, parties and full hearing history
• Never miss a date: hearing calendar with reminders in the morning and evening
• Link tasks, invoices, documents and expenses to a case
• Fast search across all your cases, even in large firms

CLIENTS, INVOICES AND ACCOUNTS
• Client directory with balances and receipts
• Create GST invoices with your own layout, logo and bank details, share as PDF
• Send invoices by email or share them through WhatsApp or your mail app
• Record expenses and payments, track receivables
• Reports you can share with partners and clients

YOUR TEAM
• Add users and employees, set designations, reporting lines and permissions
• Attendance with QR code and location check at the office
• Leave, loans and payroll
• Assign tasks, track progress, approve requests

FILES
• Organise case documents in folders
• Open, preview and share from your phone

PRIVATE AND SECURE
• End-to-end encryption: case, client and accounting data and uploaded files are encrypted on your device before they reach the server
• Face ID unlock
• Per-person permissions so each member sees only what they should
• Account deletion available inside the app (Settings → Account)

AVDOK ON EVERY DEVICE
Your data stays in sync across iPhone, Android, Mac, Windows and the web at app.avdok.com.

Avdok subscriptions are managed on the Avdok website and desktop apps. The iPhone app does not sell or take payments.
```

## Screenshots (iPhone 6.9" – 1290 × 2796)

Upload in this order from `screenshots/store/ios-6.9in_1290x2796/` (5 files, limit 10):
1. `01-dashboard-light-dark-split.png`
2. `02-cases.png`
3. `03-calendar.png`
4. `04-files.png`
5. `05-invoice-settings.png`

6.9" screenshots are scaled down by Apple for smaller iPhones, so no other iPhone size is needed.
### iPad 13" (2752 × 2064, landscape) – rendered 2026-12-10

The Xcode target is universal (`TARGETED_DEVICE_FAMILY = 1,2`), so iPad screenshots are mandatory. Upload from `screenshots/store/ipad-13in_2752x2064/` (6 files, limit 10), in this order:
1. `01-dashboard-light-dark-split.png`
2. `02-cases.png`
3. `03-calendar.png`
4. `04-invoices.png`
5. `05-reports.png`
6. `06-files.png`

The app switches to its wide layout at 1000 pt, and a 13" iPad (1032 pt portrait) gets it, so these show what an iPad shows. Regenerate with `PYTHONPATH=. python3 ipad_store.py` from `screenshots/tools/`. The 13" set is also used for 11" iPads, so no second iPad size is needed.

## App Privacy ("nutrition label")

Matches `ios/Runner/PrivacyInfo.xcprivacy`. Tracking: **No**. Every type below is **Linked to the user**, purpose **App Functionality** only, **not** used for tracking or advertising.

| Category | Data type |
|---|---|
| Contact Info | Name, Email Address, Phone Number |
| Financial Info | Other Financial Info (invoices, expenses) |
| Location | Precise Location (attendance check, only while in use) |
| User Content | Photos or Videos (profile picture), Other User Content (cases, files, notes) |
| Identifiers | User ID, Device ID (push notification token) |

## App Review Information

- Sign-in required: **Yes**, but the reviewer can **create their own account** in the app (no demo login needed). Tick "Sign-in required", leave username and password empty, and put the instructions below in the Notes box.
- **TODO – Contact:** first name, last name, phone, email.

**Notes for the reviewer (paste)**
```
Avdok is a practice-management tool for law firms. No demo login is needed: please create a new account in the app (email + password) and set up a firm. A new firm starts with a free 7-day trial, so every feature is available without any payment.

Subscriptions: the iPhone app contains no in-app purchase, no prices and no checkout. A firm subscribes on our website (app.avdok.com) or the desktop apps, and then uses the same account on iPhone. On iPhone, when a plan is missing or expired, the app shows the message "Payments are only available in the desktop apps and on the web." with an "Open in browser" button. A new account is on the trial, so you will not see this screen during the trial.

Permissions: Camera (scan the office attendance QR code), Location while in use (verify attendance at the office), Photo Library (profile picture), Face ID (optional app lock), Notifications (hearing and task reminders).

Account deletion: Settings → Account → Delete Account.

End-to-end encryption: case, client and accounting data is encrypted on the device with the user's login password. After sign-up the app asks you to download a recovery key; please save it, then continue.
```

Sign in with Apple: not offered (email + password only), so guideline 4.8 does not apply.

## Export compliance

The app ships its own end-to-end encryption (AES-256-GCM, X25519, HKDF, HMAC-SHA256, Argon2id, standard algorithms, nothing proprietary). A declaration exists in App Store Connect (id `6ddb8af2-d6cb-41ba-8f22-b536ddfb9514`, created 2026-12-10, state CREATED; third-party/standard crypto = yes, proprietary = no, French store = yes).

`ITSAppUsesNonExemptEncryption` is deliberately **absent** from `ios/Runner/Info.plist`. With `true`, altool rejects the upload (error 90592) until the declaration has an Apple-issued `ITSEncryptionExportComplianceCode`. Without the key the upload succeeds and App Store Connect asks the question per build; answer "uses encryption" and link the declaration. When Apple has issued the code, put `ITSAppUsesNonExemptEncryption=true` and `ITSEncryptionExportComplianceCode=<code>` into Info.plist to skip the question.

## Pricing and availability

Price: Free · Availability: all countries (or India only, owner's choice) · No in-app purchases to configure.
