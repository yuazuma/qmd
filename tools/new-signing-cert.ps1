#Requires -Version 5.1
<#
.SYNOPSIS
    Windows の実行ファイルに署名する自己署名の証明書を作り、このリポジトリの Secrets に登録する。
    **既に登録してあれば何もしない**（作り直すときは -Force）。

.DESCRIPTION
    - 証明書: コード署名用・主体者 CN=qmd（固有名詞は qmd だけ）・RSA 3072・SHA-256・有効期間は -Years 年
    - 登録する Secrets（release.yml の「署名する（Windows）」が読む）:
        WINDOWS_SIGNING_PFX_BASE64    秘密鍵ごとの PFX を Base64 にしたもの
        WINDOWS_SIGNING_PFX_PASSWORD  PFX の合言葉（ここで乱数から作る）
    - 秘密鍵は手元に残さない（登録した後で、証明書ストアからも一時の PFX も消す）。
      公開鍵の証明書（.cer）は release.yml が PFX から書き出して Release に添える
    - 合言葉と鍵は画面に出さない。拇印と有効期限だけを出す

    先に要るもの: gh（このリポジトリの Secrets を書ける権限でログイン済み）。

.PARAMETER Repository
    登録先のリポジトリ。既定は yuazuma/qmd。

.PARAMETER Years
    証明書の有効期間（年）。既定は 5。

.PARAMETER Force
    既に登録してあっても、作り直して上書きする（前の証明書を信頼済みの PC では、新しい .cer を入れ直す）。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\new-signing-cert.ps1
#>
[CmdletBinding()]
param(
    [string]$Repository = 'yuazuma/qmd',
    [int]$Years = 5,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
# Cert: ドライブはこのモジュールが用意する。自動読み込みはコマンドの名前でしか働かず、ドライブの名前では読み込まれない
Import-Module Microsoft.PowerShell.Security
$secretPfx = 'WINDOWS_SIGNING_PFX_BASE64'
$secretPassword = 'WINDOWS_SIGNING_PFX_PASSWORD'

function Fail([string]$message) {
    Write-Host "失敗: $message" -ForegroundColor Red
    exit 1
}

# --- 登録済みかを見る（Secrets は名前だけ読める） ---
$names = & gh secret list -R $Repository --json name --jq '.[].name'
if ($LASTEXITCODE -ne 0) { Fail "gh secret list が失敗した（gh auth status でログインと権限を確かめる）" }
$registered = @($secretPfx, $secretPassword) | Where-Object { $names -contains $_ }
if ($registered.Count -eq 2 -and -not $Force) {
    Write-Host "登録済み: $($registered -join '・')（$Repository）。作り直すときは -Force"
    exit 0
}
if ($registered.Count -eq 1) {
    Write-Host "片方だけ登録されている（$($registered -join '')）。両方を作り直す" -ForegroundColor Yellow
}

# --- 作る ---
$cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=qmd' -FriendlyName 'qmd' `
    -KeyAlgorithm RSA -KeyLength 3072 -HashAlgorithm SHA256 -KeyExportPolicy Exportable `
    -CertStoreLocation 'Cert:\CurrentUser\My' -NotAfter (Get-Date).AddYears($Years)
$pfx = Join-Path $env:TEMP "qmd-signing-$PID.pfx"
try {
    # 合言葉は 16 進の 64 字（引用符や空白を含まないので、gh へそのまま渡せる）
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $password = -join ($bytes | ForEach-Object { $_.ToString('x2') })
    $secure = ConvertTo-SecureString $password -AsPlainText -Force
    Export-PfxCertificate -Cert $cert -FilePath $pfx -Password $secure | Out-Null
    $base64 = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($pfx))

    # --- 登録する ---
    & gh secret set $secretPfx -R $Repository --body $base64 | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail "$secretPfx を登録できない" }
    & gh secret set $secretPassword -R $Repository --body $password | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail "$secretPassword を登録できない" }

    Write-Host "登録した: $secretPfx・$secretPassword（$Repository）" -ForegroundColor Green
    Write-Host "主体者: $($cert.Subject)"
    Write-Host "拇印: $($cert.Thumbprint)"
    Write-Host "有効期限: $($cert.NotAfter.ToString('yyyy-MM-dd'))"
} finally {
    # 秘密鍵を手元に残さない
    Remove-Item $pfx -ErrorAction SilentlyContinue
    Remove-Item "Cert:\CurrentUser\My\$($cert.Thumbprint)" -DeleteKey -ErrorAction SilentlyContinue
    $base64 = $null
    $password = $null
}
