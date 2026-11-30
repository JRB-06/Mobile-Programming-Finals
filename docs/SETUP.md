# Dev Setup: Flutter + Android Emulator (Pixel 8) on Windows, without Android Studio

Tested target: Windows 11, Intel CPU. Commands are **PowerShell**.
Install everything under `D:\dev\` (no spaces in paths, and not under Program Files).

## Versions

| Tool | Version | Why |
|---|---|---|
| JDK | **Eclipse Temurin 17 (LTS)** | Flutter's Android Gradle Plugin builds target 17. 21 also works, but 17 has the fewest surprises. |
| Flutter | **3.50.1 stable** (Dart 3.14) | Both teammates should use the same version (`flutter --version`) |
| Android cmdline-tools | **latest** | Replaces Android Studio's SDK manager |
| Android platform | `platforms;android-36` (**required** by Flutter 3.50) + `platforms;android-35` | Missing 36 makes `flutter doctor` fail and the first build slow |
| Build tools | `build-tools;36.0.0` (+ `35.0.0`) | |
| Emulator image | `system-images;android-35;google_apis_playstore;x86_64` | x86_64 runs fast on Intel through the hypervisor |
| Device profile | `pixel_8` | |
| Editor | VS Code + **Flutter** extension (installs Dart too) | |

## 1. Install the JDK
```powershell
winget install EclipseAdoptium.Temurin.17.JDK
```
Note the install path (usually `C:\Program Files\Eclipse Adoptium\jdk-17.x.x-hotspot`).

## 2. Install Flutter
1. Download the **Windows stable zip** from https://docs.flutter.dev/get-started/install/windows (the "Android" path).
2. Extract it so you have `D:\dev\flutter\bin\flutter.bat`.

## 3. Install the Android command-line tools
1. Open https://developer.android.com/studio, scroll to **"Command line tools only"**, and download the Windows zip.
2. Extract it. The zip contains a `cmdline-tools` folder. Rearrange it so the final layout is exactly:
```
D:\dev\Android\Sdk\cmdline-tools\latest\bin\sdkmanager.bat
```
   (Create the `latest` folder and move `bin`, `lib` and the other contents into it. The tools refuse to work without this layout.)

## 4. Environment variables (user level)
Run this once, then **close and reopen** the terminal (and VS Code):
```powershell
$jdk = (Get-ChildItem "C:\Program Files\Eclipse Adoptium" -Directory | Where-Object Name -like "jdk-17*" | Select-Object -First 1).FullName
[Environment]::SetEnvironmentVariable("JAVA_HOME", $jdk, "User")
[Environment]::SetEnvironmentVariable("ANDROID_HOME", "D:\dev\Android\Sdk", "User")
$p = [Environment]::GetEnvironmentVariable("Path", "User")
$add = "D:\dev\flutter\bin;D:\dev\Android\Sdk\cmdline-tools\latest\bin;D:\dev\Android\Sdk\platform-tools;D:\dev\Android\Sdk\emulator"
[Environment]::SetEnvironmentVariable("Path", "$p;$add", "User")
```
Check:
```powershell
java -version        # 17.x
sdkmanager --version
flutter --version
```

## 5. Enable hardware acceleration
The emulator on Intel uses **Windows Hypervisor Platform (WHPX)**.
1. Make sure **virtualization (VT-x)** is enabled in the BIOS. Task Manager → Performance → CPU shows "Virtualization: Enabled".
2. In an **admin** PowerShell:
```powershell
Enable-WindowsOptionalFeature -Online -FeatureName HypervisorPlatform -All
```
3. Reboot.

## 6. Install the SDK packages
```powershell
sdkmanager --install "platform-tools" "emulator" "platforms;android-36" "build-tools;36.0.0" "platforms;android-35" "build-tools;35.0.0" "system-images;android-35;google_apis_playstore;x86_64"
sdkmanager --licenses      # press y for each
```
(About 3–4 GB download. The terminal can look frozen during the system-image download, so let it finish.)

Ignore the "sdkmanager is deprecated, use Android CLI" warning. Do **not** switch to the new `android` binary: on this machine Smart App Control blocks its bundled Java runtime.

## 7. Create the Pixel 8 emulator
```powershell
avdmanager create avd -n pixel8 -k "system-images;android-35;google_apis_playstore;x86_64" -d pixel_8
```
Answer `no` to "custom hardware profile".
An `Error: Could not load devices from ...\devices.xml` message is harmless. The AVD is still created (check `%USERPROFILE%\.android\avd\pixel8.avd`).

Optional tuning in `%USERPROFILE%\.android\avd\pixel8.avd\config.ini`:
```
hw.keyboard=yes        # type with your PC keyboard
hw.ramSize=4096
hw.gpu.enabled=yes
hw.gpu.mode=host
```

Check that acceleration works:
```powershell
emulator -accel-check     # should say WHPX is installed and usable
```

## 8. Point Flutter at the SDK
```powershell
flutter config --android-sdk D:\dev\Android\Sdk
flutter config --jdk-dir "$env:JAVA_HOME"
flutter doctor --android-licenses
flutter doctor -v
```
Expected: ✓ Flutter, ✓ Android toolchain. **Ignore** "Android Studio (not installed)" and "Visual Studio" (only needed for Windows desktop apps). Chrome is optional.

## 9. Run it
```powershell
flutter emulators --launch pixel8     # or: emulator -avd pixel8
flutter devices                        # should list "sdk gphone64 x86 64"
flutter create smoke_test
cd smoke_test
flutter run
```
The **first build takes 5–15 min** (it downloads Gradle, ~240 MB, plus the Android dependencies into `%USERPROFILE%\.gradle`). Later builds take ~30–60 s. Keep `flutter run` open and use `r` (hot reload) and `R` (hot restart) instead of re-running.
**Never start a second `flutter run` while the first is still on `assembleDebug`.** The second one waits on the Gradle download lock and fails with `Timeout ... waiting for exclusive access`.

In VS Code: open the project, click the device name in the status bar (bottom right), pick **pixel8**, and press F5.

## 9b. Install the APK on the Samsung Galaxy Tab A7

Develop on the Pixel 8 emulator as usual. To put a build on the tablet:

1. **Enable developer mode** on the tablet: Settings → About tablet → Software information → tap **Build number** 7 times.
2. Go to Settings → Developer options and turn on **USB debugging**.
3. Plug in the tablet with USB and accept the "Allow USB debugging?" prompt. `flutter devices` should now list it (e.g. `SM T500`).
4. Then either:
   - **Run it directly:** `flutter run -d <device-id> --dart-define-from-file=env.json`
   - **Or build an APK and install it:**
     ```powershell
     flutter build apk --release --dart-define-from-file=env.json
     adb install -r build\app\outputs\flutter-apk\app-release.apk
     ```
     The APK can also be copied to the tablet and opened there; allow "Install unknown apps" for the file manager when asked.

Notes:
- The Tab A7 runs Android 10–12 (API 29–31) and an arm64 CPU. Min SDK 24 covers it, and the release APK includes arm64 by default.
- `--dart-define-from-file=env.json` must be passed when building, or the APK has no Supabase URL or key.
- The release build is signed with the debug key from the Flutter template. That's fine for sideloading. Don't publish it.
- Check the layout on the tablet's wider screen (about 800 × 1280 dp portrait) before the demo.
- If the tablet isn't listed, try another USB cable or port, and set the USB mode to "File transfer".

## 10. Supabase
1. Create a free project at https://supabase.com.
2. Go to Project Settings → API Keys and copy the **Project URL** and the **Publishable key** (`sb_publishable_...`). The publishable key is the anon key.
3. Put them in `env.json` at the repo root. It is git-ignored. Never put the secret key in it.
```json
{ "SUPABASE_URL": "https://xxxx.supabase.co", "SUPABASE_ANON_KEY": "sb_publishable_..." }
```
4. Run with `flutter run --dart-define-from-file=env.json`. Without these values the app stops at startup with an error that names the missing key.
5. Go to Authentication → Sign In / Providers → Email and turn off **Confirm email**. The built-in email sender only delivers to Supabase team members (ADR 0004), so signups from other addresses fail while it is on.
6. Go to Authentication → URL Configuration and add `com.lospolloshermanos.app://login-callback` to the redirect URLs. Google sign-in and password reset links return to the app through it.
7. Google sign-in:
   1. In Google Cloud Console, go to APIs & Services → Credentials and create an OAuth client ID of type **Web application**.
   2. Add `https://<project-ref>.supabase.co/auth/v1/callback` as an authorized redirect URI.
   3. In Supabase, go to Authentication → Sign In / Providers → Google, turn it on, and paste the client ID and client secret.

## 11. Integration tests (env.test.json)
The tests in `test/integration` run against a hosted Supabase test project. Use a separate project, never the real one.
1. Copy `env.test.example.json` to `env.test.json` at the repo root. It is git-ignored.
2. Fill in `SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY` from the test project. The service role key bypasses RLS, so keep it out of the app and out of git.
3. Link the CLI to the test project: `npx supabase link --project-ref <test-project-ref>`. Run `npx supabase login` once before this. `supabase/config.jsonc` is committed, so `init` is not needed. Check which project is linked before you continue, because `db push` changes whatever project is linked, and pushing to the real project is a mistake.
4. Push the migrations: `npx supabase db push --remote`. Without `--remote`, CLI v3 targets a local Docker database.
5. Run `flutter test test/integration --concurrency=1`. They carry the `integration` tag, so `flutter test -t integration --concurrency=1` also works. Keep `--concurrency=1`: `fixture_test` inserts pharmacists and products, and the catalog suite counts them when the two run in parallel.
6. For unit tests only, run `flutter test --exclude-tags integration`. A plain `flutter test` also runs the integration files in parallel when `env.test.json` exists.

Without `env.test.json` the tests skip.

The catalog suite seeds the `SeedIds` fixtures and checks only those rows, so the demo data can share the project. Paging expects all 25 visible fixtures and at most 40 products in total. The inventory suite deletes every pharmacist, category and product that is neither a fixture nor a demo row (matched by name from `docs/mock-data`). Run the integration tests with `-j 1` (same as `--concurrency=1`): the files share one project and fail when they run in parallel.

## 12. Demo data (seed tool)
`dart run tool/seed.dart` loads `docs/mock-data/*.csv` into the project, including the Admin `admin@lospollos.test`. It reads `env.test.json` by default; pass `--env <file>` for another project. A second run adds nothing and resets the seeded Orders to their CSV status.

Never put `SUPABASE_SERVICE_ROLE_KEY` in `env.json`: that file goes to `--dart-define-from-file`, so the key would ship inside the app.

## Troubleshooting

| Problem | Fix |
|---|---|
| `cmdline-tools component is missing` | The folder layout from step 3 is wrong. It must be `cmdline-tools\latest\bin`. |
| Emulator shows a black screen or crashes | `emulator -avd pixel8 -gpu swiftshader_indirect` |
| Emulator very slow, "x86 emulation requires hardware acceleration" | Step 5 isn't done (BIOS VT-x or HypervisorPlatform), or you didn't reboot |
| Gradle error about the Java version | `flutter config --jdk-dir "<path to jdk-17>"` |
| `npx.ps1 cannot be loaded because running scripts is disabled` | Use `npx.cmd`, or run `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once |
| `flutter` not recognized | Reopen the terminal. Check PATH from step 4. |
| Emulator can't reach the internet | Cold boot it: `emulator -avd pixel8 -no-snapshot-load` |
| `Timeout of 120000 reached waiting for exclusive access` | Another build is still downloading Gradle. Wait for it to finish, or run `cd android; .\gradlew --stop` and run again. |
| `cmdline-tools` → `ClassNotFoundException SdkManagerCli` | `lib` is not inside `latest`. Move everything into `cmdline-tools\latest`. |
| Builds slow in general | Add the project folder and `%USERPROFILE%\.gradle` to the Windows Defender exclusions |
| Disk space | SDK + image + Gradle cache is ~10 GB. Keep it on D:. |
