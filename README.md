# CoordiNet – research meetings, attendance & funding calls

An Android app for Research Coordinator meetings. The coordinator scans the barcode or QR code on each
faculty member's college ID card. The app reads the **faculty code**, looks it up in the faculty list,
and marks the person **Present** or **Late**.

All data is shared through **Firebase** (free plan). Everyone who installs the app and logs in sees the
same meetings and who is present or absent, updating live. Scans made without internet are saved on the
phone and upload automatically when the connection returns.

## Features
- **Login and logout** with email and password, plus "Forgot password?"
  - **Coordinators** scan ID cards and manage meetings and faculty
  - **Faculty** see everyone's presence and absence, the reports, and their own history
  - The **first account** created becomes the coordinator. Coordinators can make others coordinators
    in profile icon → **App users**
- **Shared and live**: every phone sees the same data; meeting screens update as cards are scanned
- **Meeting reminders** on each phone: the day before and 1 hour before (profile icon → Meeting reminders on/off)
- **Department filter** in Meetings, Reports, Faculty and Dashboard
- **Agenda & minutes** for each meeting, plus a link to a PDF or Drive document
- **Interactive dashboard**: choose 3 months / 6 months / 1 year / all and a department; tap any card, month bar,
  department or name to see the meetings and faculty behind the number
- **🔔 Notifications**: bell with a count of new items (upcoming meetings, new minutes, your absences,
  attendance below 75%); reminders show a bell icon in the phone's status bar
- **Geotagged meeting photos**: coordinators take a photo during the meeting; date, time, address and GPS position
  are stamped on it. Open in Google Maps or share from the photo screen
- **Faculty photos** (take a photo of the ID card photo, or pick from the gallery), shown when the card is scanned
- **Funding calls** (Funding tab): coordinators add grant calls (ANRF/SERB, DST, DBT, ...) with deadline, amount,
  link and eligibility notes; days-left countdown; faculty tap **I'm applying**; reminders 7 days before for everyone,
  and 1 day before and on the deadline morning for applicants; share a call to WhatsApp
- **Import funding calls from Excel/CSV** (Funding tab → ⋮ → Import from Excel): columns like
  Agency | Scheme | Deadline | Link | Notes; dates in any common format, or "Throughout the year" for always-open
  calls; preview before adding; calls already in the app, repeated rows and past deadlines are skipped
- **Attendance history**: each faculty member's meetings with Present / Late / Absent, totals and %
  (faculty: **My attendance** tab; coordinators: tap a name in Reports, or the history icon in Faculty)
- **Faculty list**: add one at a time, or paste a whole list from Excel (`Code, Name, Department, Phone`)
- **Meetings**: title, venue, date and time, and a "late after N minutes" rule
- **Continuous scanning** of ID card barcodes (Code 128, Code 39, EAN, ...) and QR codes: green for Present, orange for Late, grey for Already marked, red for Not registered
  - Unknown code: add the faculty member on the spot and mark them
  - Duplicate scans are blocked (one entry per faculty per meeting)
  - Torch and front/back camera switch
- **Manual entry** for anyone who forgot their card, plus a "Mark" button on the Absent list
- **Present / Late / Absent** counts and lists for each meeting
- **Reports**: each faculty member's attendance % across all meetings (sort by lowest first)
- **Export to CSV** (opens in Excel or Google Sheets), shared through WhatsApp, Gmail or Drive

## Firebase setup (one time, about 10 minutes)
1. Go to https://console.firebase.google.com and sign in with a Google account → **Create a project**
   (any name, Google Analytics can be off).
2. **Build → Authentication → Get started → Sign-in method → Email/Password → Enable → Save.**
3. **Build → Firestore Database → Create database** → choose a location near you (e.g. `asia-south1`, Mumbai)
   → start in **production mode**.
4. In Firestore open the **Rules** tab (and again whenever `firestore.rules` changes), delete everything, paste the contents of `firestore.rules`
   from this repository, and click **Publish**.
5. **Project settings (gear icon) → Your apps → Android icon.** Package name must be exactly
   `edu.college.rc.faculty_attendance`. Click **Register app**, then **Download google-services.json**.
   (Skip the remaining Gradle steps; the build handles them.)
6. Upload `google-services.json` to this GitHub repository, next to `README.md`
   (**Add file → Upload files → Commit**). GitHub then builds a new APK automatically.
7. Install the new APK. The **first person to create an account becomes the coordinator**, so do this
   yourself first. Everyone else then creates their own account with their faculty code.

Without `google-services.json` the APK still builds, but opens on a "Firebase is not set up yet" screen.

Note: data saved by the old offline version stays on that phone and is not copied to Firebase.
Export the faculty list from the old version (Faculty → ⋮ → Export list) and import it into the new one.

## Get the APK free with GitHub (no Android Studio needed)
1. Create a free account at github.com and make a **new repository** (Private is fine).
2. Upload all the files in this folder, including the hidden `.github` folder.
   - Easiest way: on the repository page choose **Add file → Upload files** and drag in the
     unzipped folder's contents. If the `.github` folder doesn't upload, create the file
     `.github/workflows/build-apk.yml` with **Add file → Create new file** and paste its contents.
3. Open the **Actions** tab. The "Build Android APK" job runs automatically (about 6–10 minutes).
4. When it shows a green tick, open the run and download **CoordiNet-APK** (a zip with `app-release.apk`).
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
3. Scan one card first and check the **Code read** line on the scan screen.

## If your ID card QR has a different format
`lib/qr_parser.dart` already handles a plain code, a URL (`?code=…`, `?id=…`, or the last path part),
labelled text (`Emp Code: FAC1023`) and separated fields (`FAC1023|Name|Dept`).
If your card uses something else, change `extractFacultyCode()` there and push again.
GitHub will rebuild the APK.

## Project structure
```
lib/
  main.dart                   app start, login gate, tabs for each role
  session.dart                login/logout, user roles, Firebase config
  db.dart                     Firestore data: faculty, meetings, attendance, history
  qr_parser.dart              QR text -> faculty code
  csv_utils.dart              CSV export/share and import parsing
  screens/
    meetings_tab.dart         meeting list + create/edit form
    meeting_detail_screen.dart  present/late/absent, manual entry, export
    scan_screen.dart          camera QR scanner
    faculty_tab.dart          faculty list, add/edit, import
    reports_tab.dart          attendance % per faculty
    history_screen.dart       one faculty member's attendance history
    login_screen.dart         login, create account, forgot password
    account_screen.dart       profile menu (log out), App users (roles)
firestore.rules               Firebase security rules (paste into the console)
.github/workflows/build-apk.yml   free cloud APK build
```

## Ideas for later
- Back up / restore the database file to Google Drive
- PDF attendance sheet with signatures
