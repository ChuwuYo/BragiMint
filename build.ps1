# Run from the project root in PowerShell:
# Release build (bumps pubspec.yaml & lib/constants.dart):
#   .\build.ps1 -Version "0.3.1"
# Release build + zip archive + Inno Setup installer:
#   .\build.ps1 -Version "0.3.1" -PackageZip -PackageInstaller
# CI / rolling build (no version bump, strict format check, zip + installer output):
#   .\build.ps1 -SkipVersionBump -CheckFormatOnly -PackageZip -ZipPath "dist\BragiMint-windows-x64-nightly.zip" -PackageInstaller -InstallerPath "dist\BragiMint-windows-x64-nightly-setup.exe"

param (
    [string]$Version = "",
    [switch]$SkipVersionBump,
    [switch]$CheckFormatOnly,
    [switch]$PackageZip,
    [string]$ZipPath = "",
    [switch]$PackageInstaller,
    [string]$InstallerPath = "",
    [string]$DisplayVersion = ""
)

if ($SkipVersionBump -and -not [string]::IsNullOrWhiteSpace($Version)) {
    Write-Host "Error: -Version cannot be combined with -SkipVersionBump" -ForegroundColor Red
    exit 1
}

if (-not $PackageZip -and -not [string]::IsNullOrWhiteSpace($ZipPath)) {
    Write-Host "Error: -ZipPath requires -PackageZip" -ForegroundColor Red
    exit 1
}

if (-not $PackageInstaller -and -not [string]::IsNullOrWhiteSpace($InstallerPath)) {
    Write-Host "Error: -InstallerPath requires -PackageInstaller" -ForegroundColor Red
    exit 1
}

if (-not $PackageInstaller -and -not [string]::IsNullOrWhiteSpace($DisplayVersion)) {
    Write-Host "Error: -DisplayVersion requires -PackageInstaller" -ForegroundColor Red
    exit 1
}

if (-not $SkipVersionBump) {
    if ([string]::IsNullOrWhiteSpace($Version) -or $Version -notmatch '^\d+\.\d+\.\d+$') {
        Write-Host "Error: invalid version format, expected x.y.z (for example 0.3.1), or pass -SkipVersionBump" -ForegroundColor Red
        exit 1
    }
}

$pubspecPath = "pubspec.yaml"
$constantsPath = "lib\constants.dart"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path $pubspecPath)) {
    Write-Host "Error: pubspec.yaml not found" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $constantsPath)) {
    Write-Host "Error: lib\constants.dart not found" -ForegroundColor Red
    exit 1
}

Write-Host "--- Automated check and Windows release build ---" -ForegroundColor Cyan

$issPath = $null
$isccPath = $null
$tempIslPath = $null
$exitCode = 1
$versionBumped = $false
$buildSucceeded = $false

try {
    if ($PackageInstaller) {
        $issResolved = Resolve-Path "packaging\windows\bragimint.iss" -ErrorAction SilentlyContinue
        if (-not $issResolved) {
            throw "Inno Setup script not found: packaging\windows\bragimint.iss"
        }
        $issPath = $issResolved.Path

        $isccCandidates = @()
        $cmdIscc = Get-Command ISCC.exe -ErrorAction SilentlyContinue
        if ($cmdIscc) {
            $isccCandidates += $cmdIscc.Source
        }
        foreach ($baseDir in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
            if ([string]::IsNullOrWhiteSpace($baseDir)) { continue }
            foreach ($folder in @("Inno Setup 6", "Inno Setup 7")) {
                $isccCandidates += (Join-Path $baseDir "$folder\ISCC.exe")
            }
        }
        $isccPath = $isccCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
        if ([string]::IsNullOrWhiteSpace($isccPath)) {
            throw "Inno Setup compiler (ISCC.exe) not found. Install Inno Setup 6+ or add ISCC.exe to PATH."
        }

        $innoDir = Split-Path -Parent $isccPath
        $builtinIsl = Join-Path $innoDir "Languages\ChineseSimplified.isl"
        if (-not (Test-Path $builtinIsl)) {
            # Official Inno Setup 6.7.1 Simplified Chinese translation
            $islUrl = "https://raw.githubusercontent.com/jrsoftware/issrc/is-6_7_1/Files/Languages/Unofficial/ChineseSimplified.isl"
            $expectedIslSha256 = "7d544b9bb1d142cfa11f2e5d3cc8abe2e55f8e066c5124e3772675aa236e1278"
            $tempIslPath = Join-Path ([System.IO.Path]::GetTempPath()) ("bragimint-zh-" + [guid]::NewGuid().ToString("N") + ".isl")
            Write-Host "Downloading official Inno Setup ChineseSimplified.isl..." -ForegroundColor Cyan
            Invoke-WebRequest -Uri $islUrl -OutFile $tempIslPath -UseBasicParsing -ErrorAction Stop
            $actualIslSha256 = (Get-FileHash -Path $tempIslPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
            if ($actualIslSha256 -ne $expectedIslSha256) {
                throw "ChineseSimplified.isl SHA-256 mismatch: expected $expectedIslSha256, got $actualIslSha256"
            }
        }
    }

    # 1. Format check
if ($CheckFormatOnly) {
    Write-Host "Checking dart format (strict)..." -ForegroundColor Cyan
    dart format --output=none --set-exit-if-changed .
} else {
    Write-Host "Running dart format ..." -ForegroundColor Cyan
    dart format .
}
if ($LASTEXITCODE -ne 0) {
    Write-Host "[ERROR] dart format failed, aborting build." -ForegroundColor Red
    exit $LASTEXITCODE
}

# 2. Static analysis
Write-Host "Running flutter analyze..." -ForegroundColor Cyan
flutter analyze
if ($LASTEXITCODE -ne 0) {
    Write-Host "[ERROR] flutter analyze failed, aborting build." -ForegroundColor Red
    exit $LASTEXITCODE
}

# 3. Unit tests
Write-Host "Running flutter test..." -ForegroundColor Cyan
flutter test
if ($LASTEXITCODE -ne 0) {
    Write-Host "[ERROR] flutter test failed, aborting build." -ForegroundColor Red
    exit $LASTEXITCODE
}

    # 4. Read (and optionally bump) version in pubspec.yaml and lib/constants.dart
    $pubspecContent = Get-Content $pubspecPath -Raw -Encoding UTF8
    $constantsContent = Get-Content $constantsPath -Raw -Encoding UTF8
    $pubspecMatched = $pubspecContent -match "version:\s*([\d\.]+)\+(\d+)"
    if (-not $pubspecMatched) {
        Write-Host "[ERROR] No valid version (x.y.z+n) found in pubspec.yaml" -ForegroundColor Red
        exit 1
    }
    $oldVersionName = $Matches[1]
    $oldBuildNumber = [int]$Matches[2]

    $constantsMatched = $constantsContent -match "static const String appVersion = '([^']+)';"
    if (-not $constantsMatched) {
        Write-Host "[ERROR] AppConstants.appVersion not found in lib\constants.dart" -ForegroundColor Red
        exit 1
    }
    $oldAppVersion = $Matches[1]

    $resolvedVersion = $oldVersionName
    $resolvedBuildNumber = $oldBuildNumber
    if (-not $SkipVersionBump) {
        # Auto-increment the build number
        $newBuildNumber = $oldBuildNumber + 1
        $newFullVersion = "$Version+$newBuildNumber"

        $newPubspecContent = $pubspecContent -replace "version:\s*[\d\.]+\+\d+", "version: $newFullVersion"
        $newConstantsContent = $constantsContent -replace "static const String appVersion = '[^']+';", "static const String appVersion = '$Version';"

        # Write back as UTF-8 without BOM
        [System.IO.File]::WriteAllText((Resolve-Path $pubspecPath), $newPubspecContent, $utf8NoBom)
        [System.IO.File]::WriteAllText((Resolve-Path $constantsPath), $newConstantsContent, $utf8NoBom)

        $resolvedVersion = $Version
        $resolvedBuildNumber = $newBuildNumber
        $versionBumped = $true
        Write-Host "[OK] Version updated: $oldVersionName+$oldBuildNumber -> $newFullVersion (AppConstants.appVersion: $oldAppVersion -> $Version)" -ForegroundColor Green
    } else {
        Write-Host "[INFO] Skipping version bump (current version: $oldVersionName+$oldBuildNumber)" -ForegroundColor Yellow
    }

    function Restore-VersionFiles {
        if (-not $versionBumped) { return }
        Write-Host "Rolling back version..." -ForegroundColor Yellow
        $oldFullVersion = "$oldVersionName+$oldBuildNumber"
        $rollbackPubspec = (Get-Content $pubspecPath -Raw -Encoding UTF8) -replace "version:\s*[\d\.]+\+\d+", "version: $oldFullVersion"
        $rollbackConstants = (Get-Content $constantsPath -Raw -Encoding UTF8) -replace "static const String appVersion = '[^']+';", "static const String appVersion = '$oldAppVersion';"
        [System.IO.File]::WriteAllText((Resolve-Path $pubspecPath), $rollbackPubspec, $utf8NoBom)
        [System.IO.File]::WriteAllText((Resolve-Path $constantsPath), $rollbackConstants, $utf8NoBom)
        Write-Host "[OK] Version rolled back: $oldFullVersion (AppConstants.appVersion: $oldAppVersion)" -ForegroundColor Yellow
    }

    # 5. Run the Flutter build and optional packaging
    Write-Host "Running flutter build windows --release..." -ForegroundColor Cyan

    # Record the start time
    $startTime = Get-Date

    flutter build windows --release
    if ($LASTEXITCODE -ne 0) {
        $exitCode = $LASTEXITCODE
        throw "flutter build windows --release failed with exit code $LASTEXITCODE"
    }
    $buildSucceeded = $true

    $endTime = Get-Date
    $duration = $endTime - $startTime
    $releaseDir = (Resolve-Path "build\windows\x64\runner\Release" -ErrorAction Stop).Path
    Write-Host "`n[OK] Build succeeded." -ForegroundColor Green
    Write-Host "Elapsed: $($duration.Minutes)m $($duration.Seconds)s"
    Write-Host "Output: $releaseDir" -ForegroundColor Gray

    if ($PackageZip) {
        $targetZip = if ([string]::IsNullOrWhiteSpace($ZipPath)) {
            "build\windows\BragiMint-$resolvedVersion-windows-x64.zip"
        } else {
            $ZipPath
        }
        $targetDir = Split-Path -Parent $targetZip
        if (-not [string]::IsNullOrWhiteSpace($targetDir) -and -not (Test-Path $targetDir)) {
            New-Item -ItemType Directory -Path $targetDir -Force -ErrorAction Stop | Out-Null
        }
        if (Test-Path $targetZip) {
            Remove-Item -Path $targetZip -Force -ErrorAction Stop
        }
        Write-Host "Packaging portable zip to $targetZip..." -ForegroundColor Cyan
        Compress-Archive -Path "$releaseDir\*" -DestinationPath $targetZip -CompressionLevel Optimal -Force -ErrorAction Stop
        $resolvedZip = (Resolve-Path $targetZip -ErrorAction Stop).Path
        $sha256 = (Get-FileHash -Path $resolvedZip -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
        Write-Host "[OK] Archive created: $resolvedZip" -ForegroundColor Green
        Write-Host "SHA-256: $sha256" -ForegroundColor Gray
    }

    if ($PackageInstaller) {
        $targetInstaller = if ([string]::IsNullOrWhiteSpace($InstallerPath)) {
            "build\windows\BragiMint-$resolvedVersion-windows-x64-setup.exe"
        } else {
            $InstallerPath
        }
        $installerDir = Split-Path -Parent $targetInstaller
        if ([string]::IsNullOrWhiteSpace($installerDir)) {
            $installerDir = (Get-Location).Path
        } elseif (-not (Test-Path $installerDir)) {
            New-Item -ItemType Directory -Path $installerDir -Force -ErrorAction Stop | Out-Null
        }
        $resolvedInstallerDir = (Resolve-Path $installerDir -ErrorAction Stop).Path
        $installerBaseName = [System.IO.Path]::GetFileNameWithoutExtension($targetInstaller)
        $resolvedTargetInstaller = Join-Path $resolvedInstallerDir "$installerBaseName.exe"
        if (Test-Path $resolvedTargetInstaller) {
            Remove-Item -Path $resolvedTargetInstaller -Force -ErrorAction Stop
        }

        $installerDisplayVersion = if ([string]::IsNullOrWhiteSpace($DisplayVersion)) {
            $resolvedVersion
        } else {
            $DisplayVersion
        }
        $isccArgs = @(
            "/O$resolvedInstallerDir",
            "/F$installerBaseName",
            "/DMyAppVersion=$installerDisplayVersion",
            "/DMyAppVersionInfo=$resolvedVersion.$resolvedBuildNumber",
            "/DSourceDir=$releaseDir",
            "/DOutputBaseFilename=$installerBaseName"
        )
        if ($tempIslPath) {
            $isccArgs += "/DChineseSimplifiedFile=$tempIslPath"
        }
        $isccArgs += $issPath

        Write-Host "Packaging Inno Setup installer to $resolvedTargetInstaller..." -ForegroundColor Cyan
        & $isccPath @isccArgs
        if ($LASTEXITCODE -ne 0) {
            $exitCode = $LASTEXITCODE
            throw "ISCC.exe failed with exit code $LASTEXITCODE"
        }
        if (-not (Test-Path $resolvedTargetInstaller)) {
            throw "Expected installer not found at $resolvedTargetInstaller"
        }
        $installerSha256 = (Get-FileHash -Path $resolvedTargetInstaller -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
        Write-Host "[OK] Installer created: $resolvedTargetInstaller" -ForegroundColor Green
        Write-Host "SHA-256: $installerSha256" -ForegroundColor Gray
    }
} catch {
    Write-Host "`n[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    if (-not $buildSucceeded) {
        Restore-VersionFiles
    } else {
        Write-Host "[WARN] Build already succeeded; keeping updated version files." -ForegroundColor Yellow
    }
    exit $exitCode
} finally {
    if ($tempIslPath -and (Test-Path $tempIslPath)) {
        Remove-Item -Path $tempIslPath -Force -ErrorAction SilentlyContinue
    }
}
