# qmd

qmd の組み立て（GitHub Actions）と、配布物の置き場です。

- 配布物は Releases にあります（Windows・macOS・Linux）
- ソースコードはここには置いていません（ワークフローが組むときに、ソースのリポジトリの `in-house/` を取り出して組みます）

## ワークフロー

|ワークフロー|中身|
|---|---|
|`ci.yml`|Lint・テスト・組み立て。実行ファイルを成果物に残す（`target`: `linux` は Linux だけ、`pc` は 3 OS）|
|`release.yml`|3 OS とモバイル（Android・iOS）の配布物を組み、入れて起動できるかを確かめて成果物に残す。`publish` を true にしたときだけ Release を作る|

動かし方:

```bash
gh workflow run ci.yml      -R <このリポジトリ> -f ref=<ソースのコミット> -f target=linux
gh workflow run release.yml -R <このリポジトリ> -f ref=<ソースのコミット> -f publish=true
```

`ref` はソースのリポジトリのブランチ名かコミット ID です。

## 配布物

|OS|ファイル|
|---|---|
|Windows（x86_64）|`qmd-<版数>-windows-x86_64-setup.exe`（インストーラ）|
|macOS（Apple シリコン）|`qmd-<版数>-macos-aarch64.dmg`・`qmd-<版数>-macos-aarch64`（実行ファイル単体）|
|Linux（x86_64）|`qmd-<版数>-linux-x86_64.deb`・`qmd-<版数>-linux-x86_64.AppImage`・`qmd-<版数>-linux-x86_64`（実行ファイル単体）|
|Android（arm64-v8a・x86_64）|`qmd-<版数>-android.apk`（qmd 用の鍵で署名。識別子 jp.qmd.mobile）|
|iOS|`qmd-<版数>-ios-unsigned.ipa`（ad-hoc 署名だけ。入れる人が Apple ID で署名し直す）・`qmd-<版数>-ios-simulator.zip`|

照合値は `SHA256SUMS.txt` にあります。Release のタグは `v<版数>`（例 `v0.3.5.1-q`）で、ソースのリポジトリのコミットではなく、このリポジトリのコミットに付けます。

## 準備（初めの 1 回）

ソースのリポジトリを読み取り専用で取り出すための deploy key を登録します。

1. 鍵を作る（合言葉なし）: `ssh-keygen -t ed25519 -N "" -C qmd-build -f qmd-source-key`
2. ソースのリポジトリの Settings → Deploy keys に `qmd-source-key.pub` を登録する（Allow write access は付けない）
3. このリポジトリの Settings → Secrets and variables → Actions に、Secret `SOURCE_DEPLOY_KEY` として `qmd-source-key` の中身を登録する
4. 手元の `qmd-source-key`・`qmd-source-key.pub` を消す

鍵が合っているかは、各ジョブの最初の段（「ソースを取り出す鍵を確認する」）が出す指紋を、Deploy keys の指紋と比べて確認できます。

### Windows の署名の証明書

Windows の実行ファイルとインストーラには、自己署名の証明書（CN=qmd）で署名します。証明書は手元で作り、Secrets（`WINDOWS_SIGNING_PFX_BASE64`・`WINDOWS_SIGNING_PFX_PASSWORD`）に登録します。**登録済みなら何もしません**（作り直すときは `-Force`）。

```powershell
powershell -ExecutionPolicy Bypass -File tools\new-signing-cert.ps1
```

秘密鍵は手元に残りません。公開鍵の証明書（`qmd-signing.cer`）は release.yml が Release に添えます。Secrets が無いときは、署名せずに組みます（警告が出ます）。

### Android の署名の鍵

Android の APK には qmd 用の鍵（CN=qmd）で署名します。鍵は手元で作り、Secrets（`ANDROID_KEYSTORE_BASE64`・`ANDROID_KEYSTORE_PASSWORD`・`ANDROID_KEY_PASSWORD`）に登録します（鍵の別名 `qmd` は秘密ではないので release.yml に書いてあります）。**登録済みなら何もしません。** keytool（JDK）が要ります。

```powershell
powershell -ExecutionPolicy Bypass -File tools\new-android-keystore.ps1
```

**Android は、前の版と同じ鍵で署名した APK しか上書きで入れられません。** `-Force` で作り直すと、入れている人はアンインストールしてから入れ直すことになります。Secrets は読み出せないので、鍵の写しを持っておくときは `-BackupTo <フォルダ>` を付けて作ります。Secrets が無いときは、APK を配布物に入れません（警告が出ます）。
