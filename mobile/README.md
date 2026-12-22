# SafeCircle app (Flutter)

One codebase for the website (traveller app) and the Android app.

## Android release builds

Package: `dev.slipstream.safecircle`. minSdk 24, targetSdk 36, compileSdk 36.

```
flutter build apk --release --dart-define=SAFECIRCLE_API_URL=https://safecircle-app.duckdns.org/api
flutter build appbundle --release --dart-define=SAFECIRCLE_API_URL=https://safecircle-app.duckdns.org/api
```

Outputs: `build/app/outputs/flutter-apk/app-release.apk` and `build/app/outputs/bundle/release/app-release.aab`.
Local server from an emulator: `--dart-define=SAFECIRCLE_API_URL=http://10.0.2.2:4000`.

### Version for every Play upload

`pubspec.yaml` has `version: NAME+CODE`, for example `1.0.0+1`. NAME becomes `versionName` (shown to users),
CODE becomes `versionCode`. Play refuses an upload whose CODE is not higher than every earlier upload,
and CODE never goes back down. The automatic build below adds its run number to CODE, so its version code
rises by itself. If Play already has a higher one, raise CODE above it. Raise NAME for each release.

### Automatic APK and Play bundle

`.github/workflows/android-apk.yml` builds a signed release APK and a signed `.aab` for Play after every push
to main, or by hand from the Actions tab. Download them from the run's page (kept 30 days), which also shows
the version code. Upload the `.aab` to Play Console by hand. The build stops if a signing secret is missing.
Add these under Settings, Secrets and variables, Actions:
`ANDROID_KEYSTORE_BASE64`, `ANDROID_STORE_PASSWORD`, `ANDROID_KEY_PASSWORD`, `ANDROID_KEY_ALIAS`.
To get the first one in PowerShell: `[Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\keys\safecircle-upload.jks")) | Set-Clipboard`

### Signing key

Use Play App Signing (the default for new apps). Google keeps the key that signs what users install,
and the key you create below is only the upload key. If you lose it, Google can reset it. Without
Play App Signing, losing the key means you can never update the app again.

Create the upload key once, outside the repo and outside OneDrive (OneDrive syncs and keeps copies),
for example in `C:\keys\`:

```
keytool -genkey -v -keystore C:\keys\safecircle-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

Back the `.jks` file and its passwords up somewhere safe (a password manager). Then create
`mobile/android/key.properties` (gitignored, never commit it):

```
storePassword=...
keyPassword=...
keyAlias=upload
storeFile=C:\\keys\\safecircle-upload.jks
```

Without `key.properties` the release build is signed with the debug key. That build installs on a phone
but Play rejects it.
