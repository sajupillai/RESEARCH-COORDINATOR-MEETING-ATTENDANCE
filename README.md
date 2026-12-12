# RC Meeting Attendance (Faculty ID card QR)

An offline Android app for Research Coordinator meetings. The coordinator scans the QR code on each
faculty member's college ID card. The app reads the **faculty code**, looks it up in the faculty list,
and marks the person **Present** or **Late**.

Everything in it is free and open source: Flutter, mobile_scanner, SQLite (sqflite), share_plus.
It needs no server and no internet, and all data stays on the phone.

## Features
- **Faculty list**: add one at a time, or paste a whole list from Excel (`Code, Name, Department, Phone`)
- **Meetings**: title, venue, date and time, and a "late after N minutes" rule
- **Continuous QR scanning**: green for Present, orange for Late, grey for Already marked, red for Not registered
  - Unknown code: add the faculty member on the spot and mark them
  - Duplicate scans are blocked (one entry per faculty per meeting)
  - Torch and front/back camera switch
- **Manual entry** for anyone who forgot their card, plus a "Mark" button on the Absent list
- **Present / Late / Absent** counts and lists for each meeting
- **Reports**: each faculty member's attendance % across all meetings (sort by lowest first)
- **Export to CSV** (opens in Excel or Google Sheets), shared through WhatsApp, Gmail or Drive

## Get the APK free with GitHub (no Android Studio needed)
1. Create a free account at github.com and make a **new repository** (Private is fine).
2. Upload all the files in this folder, including the hidden `.github` folder.
   - Easiest way: on the repository page choose **Add file → Upload files** and drag in the
     unzipped folder's contents. If the `.github` folder doesn't upload, create the file
     `.github/workflows/build-apk.yml` with **Add file → Create new file** and paste its contents.
3. Open the **Actions** tab. The "Build Android APK" job runs automatically (about 6–10 minutes).
4. When it shows a green tick, open the run and download **RC-Attendance-APK** (a zip with `app-release.apk`).
5. Copy the APK to an Android phone and open it. Allow "Install unknown apps" when asked.

## Or build on your own PC
Install the Flutter SDK and Android Studio (both free), then run:
```
flutter create --platforms=android --org edu.college.rc --project-name faculty_attendance .
flutter pub get
flutter run            # with a phone connected over USB (USB debugging on)
flutter build apk      # makes build/app/outputs/flutter-apk/app-release.apk
```

## First-time setup in the app
1. **Faculty tab → ⋮ → Import list**, then paste rows such as:
   ```
   Faculty Code,Name,Department,Phone
   FAC1001,Dr. Anita Rao,CSE,9876543210
   FAC1002,Dr. Ravi Kumar,ECE,
   ```
   The codes must match what is inside the ID card QR.
2. **Meetings tab → New meeting**, then **Scan ID cards**.
3. Scan one card first and check the **QR text** line on the scan screen.

## If your ID card QR has a different format
`lib/qr_parser.dart` already handles a plain code, a URL (`?code=…`, `?id=…`, or the last path part),
labelled text (`Emp Code: FAC1023`) and separated fields (`FAC1023|Name|Dept`).
If your card uses something else, change `extractFacultyCode()` there and push again.
GitHub will rebuild the APK.

## Project structure
```
lib/
  main.dart                   app + bottom navigation
  db.dart                     SQLite tables: faculty, meetings, attendance
  qr_parser.dart              QR text -> faculty code
  csv_utils.dart              CSV export/share and import parsing
  screens/
    meetings_tab.dart         meeting list + create/edit form
    meeting_detail_screen.dart  present/late/absent, manual entry, export
    scan_screen.dart          camera QR scanner
    faculty_tab.dart          faculty list, add/edit, import
    reports_tab.dart          attendance % per faculty
.github/workflows/build-apk.yml   free cloud APK build
```

## Ideas for later
- Back up / restore the database file to Google Drive
- Several coordinator phones syncing to one shared database (e.g. PocketBase or Supabase, both open source)
- PDF attendance sheet with signatures
