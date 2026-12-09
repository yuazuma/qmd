#Requires -Version 5.1
<#
.SYNOPSIS
    Android の APK に署名する鍵（keystore）を作り、このリポジトリの Secrets に登録する。
    **既に登録してあれば何もしない**（作り直すときは -Force）。

.DESCRIPTION
    - 鍵: RSA 3072・主体者 CN=qmd（固有名詞は qmd だけ）・別名 qmd・有効期間 10000 日（Google Play の求める 25 年を超える）
    - 形式: PKCS12（keystore の合言葉と鍵の合言葉は同じ。PKCS12 は別々にできない）
    - 登録する Secrets（release.yml の「APK に署名する」が読む）:
        ANDROID_KEYSTORE_BASE64    keystore を Base64 にしたもの
        ANDROID_KEYSTORE_PASSWORD  keystore の合言葉（ここで乱数から作る）
        ANDROID_KEY_PASSWORD       鍵の合言葉（keystore と同じ）
      鍵の別名（qmd）は Secrets に置かない（秘密ではなく、置くとログの中の「qmd」がすべて *** に伏せられる）。
      release.yml の「APK に署名する」に書いてあるので、変えるときは両方を変える
    - 鍵は手元に残さない（-BackupTo を渡したときだけ、そこへ写しを置く）。合言葉と鍵は画面に出さない

    **Android は、前の版と同じ鍵で署名した APK しか上書きで入れられない。** -Force で作り直すと、入れている人は
    いったんアンインストールしてから入れ直すことになる。Secrets は読み出せないので、鍵を失いたくなければ
    -BackupTo で写しを安全な場所に置く。

    先に要るもの: gh（このリポジトリの Secrets を書ける権限でログイン済み）・keytool（JDK）。

.PARAMETER Repository
    登録先のリポジトリ。既定は yuazuma/qmd。

.PARAMETER BackupTo
    keystore の写しを置くフォルダ（合言葉は qmd-android-keystore.txt に書く）。既定は置かない。

.PARAMETER Force
    既に登録してあっても、作り直して上書きする。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\new-android-keystore.ps1
#>
[CmdletBinding()]
param(
    [string]$Repository = 'yuazuma/qmd',
    [string]$BackupTo,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$alias = 'qmd'
$secrets = @('ANDROID_KEYSTORE_BASE64', 'ANDROID_KEYSTORE_PASSWORD', 'ANDROID_KEY_PASSWORD')

function Fail([string]$message) {
    Write-Host "失敗: $message" -ForegroundColor Red
    exit 1
}

# --- 登録済みかを見る（Secrets は名前だけ読める） ---
$names = & gh secret list -R $Repository --json name --jq '.[].name'
if ($LASTEXITCODE -ne 0) { Fail "gh secret list が失敗した（gh auth status でログインと権限を確かめる）" }
$registered = @($secrets | Where-Object { $names -contains $_ })
if ($registered.Count -eq $secrets.Count -and -not $Force) {
    Write-Host "登録済み: $($registered -join '・')（$Repository）。作り直すときは -Force"
    exit 0
}
if ($registered.Count -gt 0 -and -not $Force) {
    Write-Host "一部だけ登録されている（$($registered -join '・')）。全部を作り直す" -ForegroundColor Yellow
}

# --- keytool を探す（PATH → JAVA_HOME） ---
$keytool = (Get-Command keytool -ErrorAction SilentlyContinue).Source
if (-not $keytool -and $env:JAVA_HOME) {
    $candidate = Join-Path $env:JAVA_HOME 'bin\keytool.exe'
    if (Test-Path $candidate) { $keytool = $candidate }
}
if (-not $keytool) { Fail 'keytool が見つからない（JDK を入れる。例: winget install Microsoft.OpenJDK.21）' }

# --- 作る ---
$keystore = Join-Path $env:TEMP "qmd-android-$PID.p12"
try {
    # 合言葉は 16 進の 64 字（引用符や空白を含まないので、keytool と gh へそのまま渡せる）
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $password = -join ($bytes | ForEach-Object { $_.ToString('x2') })

    # keytool は進み具合を stderr に書く。5.1 は Stop の下で 2>&1 の行をエラーにして止まるので、
    # keytool を呼ぶ間だけ Continue にし、成否は終了コードで見る
    $ErrorActionPreference = 'Continue'
    & $keytool -genkeypair -noprompt -storetype PKCS12 -keystore $keystore -alias $alias `
        -keyalg RSA -keysize 3072 -sigalg SHA256withRSA -validity 10000 -dname 'CN=qmd' `
        -storepass $password -keypass $password 2>&1 | Out-Null
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($code -ne 0 -or -not (Test-Path $keystore)) { Fail "keytool で鍵を作れない（終了コード $code）" }
    $base64 = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($keystore))

    # --- 登録する ---
    $values = @{
        'ANDROID_KEYSTORE_BASE64'   = $base64
        'ANDROID_KEYSTORE_PASSWORD' = $password
        'ANDROID_KEY_PASSWORD'      = $password
    }
    foreach ($name in $secrets) {
        & gh secret set $name -R $Repository --body $values[$name] | Out-Null
        if ($LASTEXITCODE -ne 0) { Fail "$name を登録できない" }
    }
    Write-Host "登録した: $($secrets -join '・')（$Repository）" -ForegroundColor Green

    # 指紋（SHA-256）だけを出す。APK の署名を apksigner verify --print-certs で見たときと比べられる
    $ErrorActionPreference = 'Continue'
    $list = & $keytool -list -v -storetype PKCS12 -keystore $keystore -storepass $password -alias $alias 2>&1
    $ErrorActionPreference = 'Stop'
    $list | ForEach-Object { "$_" } | Where-Object { $_ -match '^\s*(Owner|所有者|SHA256|Valid until|有効期間)' } | ForEach-Object { Write-Host $_.Trim() }

    if ($BackupTo) {
        New-Item -ItemType Directory -Force -Path $BackupTo | Out-Null
        Copy-Item $keystore (Join-Path $BackupTo 'qmd-android.p12')
        [System.IO.File]::WriteAllText((Join-Path $BackupTo 'qmd-android-keystore.txt'),
            "alias: $alias`r`npassword: $password`r`n", (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "写しを置いた: $BackupTo（qmd-android.p12・qmd-android-keystore.txt。人の目に触れない場所で保管する）"
    }
} finally {
    Remove-Item $keystore -ErrorAction SilentlyContinue
    $base64 = $null
    $password = $null
}
