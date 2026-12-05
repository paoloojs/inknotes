<#
.SYNOPSIS
    Runs InkNotes local verification gates (Fast Gate by default, Full Gate with -Full).

.DESCRIPTION
    Matches the Two-Tier Verification Gates defined in AGENTS.md:
      - Fast Gate (default):
          1. flutter gen-l10n
          2. flutter analyze
          3. flutter test
      - Full Gate (-Full):
          1. Fast Gate (gen-l10n, analyze, test)
          2. Explicit Ink Engine non-regression test suite
          3. Platform debug build (defaults to windows)
          4. Check for modified files under lib/core/ink_engine/

.PARAMETER Full
    Run the Full Verification Gate in addition to the Fast Gate.

.PARAMETER Platform
    Target platform for the Full Gate debug build (windows, linux, macos, or apk).
    Defaults to 'windows'.

.EXAMPLE
    .\tool\verify.ps1

.EXAMPLE
    .\tool\verify.ps1 -Full

.EXAMPLE
    .\tool\verify.ps1 -Full -Platform apk
#>
[CmdletBinding()]
param(
    [switch]$Full,

    [ValidateSet('windows', 'linux', 'macos', 'apk')]
    [string]$Platform = 'windows'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot

$InkRegressionTests = @(
    'test/core/ink_engine_invariants_test.dart',
    'test/core/incremental_outline_equivalence_test.dart',
    'test/core/incremental_outline_prefix_stability_test.dart',
    'test/core/incremental_outline_no_side_effects_test.dart',
    'test/core/handwriting_cursive_fidelity_test.dart',
    'test/features/live_vs_committed_test.dart'
)

function Invoke-Step {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Label,

        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    Write-Host ""
    Write-Host "==> $Label" -ForegroundColor Cyan
    Write-Host "    $FilePath $($Arguments -join ' ')" -ForegroundColor DarkGray

    & $FilePath @Arguments
    if ($LASTEXITCODE -ne 0) {
        Write-Host ""
        Write-Host "FAILED: $Label (exit code $LASTEXITCODE)" -ForegroundColor Red
        exit $LASTEXITCODE
    }
}

function Show-InkEngineDiffCheck {
    Write-Host ""
    Write-Host "==> Ink Engine Lock Check (lib/core/ink_engine/)" -ForegroundColor Cyan

    $gitCmd = Get-Command git -ErrorAction SilentlyContinue
    if (-not $gitCmd) {
        Write-Host "    git not found; skipping ink engine diff check." -ForegroundColor Yellow
        return
    }

    $unstaged = @(& git diff --name-only -- lib/core/ink_engine/ 2>$null)
    if ($LASTEXITCODE -ne 0) {
        Write-Host "    Not a git working tree; skipping ink engine diff check." -ForegroundColor Yellow
        return
    }

    $staged = @(& git diff --cached --name-only -- lib/core/ink_engine/ 2>$null)
    if ($LASTEXITCODE -ne 0) {
        $staged = @()
    }

    $changed = @($unstaged + $staged | Where-Object { $_ -and $_.Trim() -ne '' } | Sort-Object -Unique)
    if ($changed.Count -gt 0) {
        Write-Host "    WARNING: Modified files detected under lib/core/ink_engine/:" -ForegroundColor Yellow
        foreach ($file in $changed) {
            Write-Host "      - $file" -ForegroundColor Yellow
        }
        Write-Host "    Reminder (AGENTS.md): Confirm any ink pipeline edits are intentional and" -ForegroundColor Yellow
        Write-Host "    that all ink non-regression tests pass before committing." -ForegroundColor Yellow
    }
    else {
        Write-Host "    OK: No modified files under lib/core/ink_engine/." -ForegroundColor Green
    }
}

Push-Location $RepoRoot
try {
    $gateName = if ($Full) { 'Full Gate' } else { 'Fast Gate' }
    Write-Host "InkNotes Verification ($gateName)" -ForegroundColor Green
    Write-Host "Repository: $RepoRoot" -ForegroundColor DarkGray

    # Fast Gate
    Invoke-Step -Label 'Generate localizations (flutter gen-l10n)' -FilePath 'flutter' -Arguments @('gen-l10n')
    Invoke-Step -Label 'Static analysis (flutter analyze)' -FilePath 'flutter' -Arguments @('analyze')
    Invoke-Step -Label 'Full test suite (flutter test)' -FilePath 'flutter' -Arguments @('test')

    if ($Full) {
        # Explicit Ink Engine Non-Regression Suite
        $inkArgs = @('test') + $InkRegressionTests
        Invoke-Step -Label 'Ink Engine non-regression suite' -FilePath 'flutter' -Arguments $inkArgs

        # Platform Debug Build
        Invoke-Step -Label "Platform debug build (flutter build $Platform --debug)" -FilePath 'flutter' -Arguments @('build', $Platform, '--debug')

        # Ink Pipeline Lock reminder
        Show-InkEngineDiffCheck
    }

    Write-Host ""
    Write-Host "PASSED: InkNotes $gateName completed successfully." -ForegroundColor Green
}
finally {
    Pop-Location
}
