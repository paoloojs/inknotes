#!/usr/bin/env pwsh
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 InkNotes Contributors
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet("new", "list", "remove", "prune")]
    [string]$Action,

    [Parameter(Position = 1)]
    [string]$Branch,

    [Parameter(Position = 2)]
    [string]$Base = "main"
)

$ErrorActionPreference = "Stop"

function Invoke-CheckedCommand {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    & $FilePath @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Command failed with exit code ${LASTEXITCODE}: $FilePath $($Arguments -join ' ')"
    }
}

$RepoRootOutput = (& git rev-parse --show-toplevel)
if ($LASTEXITCODE -ne 0 -or -not $RepoRootOutput) {
    throw "Failed to resolve Git repository root (exit code $LASTEXITCODE)."
}
$RepoRoot = ($RepoRootOutput | Out-String).Trim()
$WtRoot = Join-Path (Split-Path $RepoRoot -Parent) "inknotes-wt"

function Get-Slug([string]$Name) {
    return ($Name -replace '[^a-zA-Z0-9._-]', '-')
}

switch ($Action) {
    "new" {
        if (-not $Branch) { throw "Specifica il nome del branch: .\tool\wt.ps1 new f0/docs-ci" }
        $Slug = Get-Slug $Branch
        $TargetDir = Join-Path $WtRoot $Slug

        if (-not (Test-Path $WtRoot)) { New-Item -ItemType Directory -Path $WtRoot | Out-Null }

        & git show-ref --verify --quiet "refs/heads/$Branch"
        $ExistsCode = $LASTEXITCODE
        if ($ExistsCode -eq 0) {
            Invoke-CheckedCommand -FilePath "git" -Arguments @("worktree", "add", $TargetDir, $Branch)
        } elseif ($ExistsCode -eq 1) {
            Invoke-CheckedCommand -FilePath "git" -Arguments @("worktree", "add", "-b", $Branch, $TargetDir, $Base)
        } else {
            throw "git show-ref failed with unexpected exit code $ExistsCode."
        }

        # Copia opzionale di file locali non tracciati (es. firma debug/locale)
        $LocalKeyProps = Join-Path $RepoRoot "android/key.properties"
        if (Test-Path $LocalKeyProps) {
            Copy-Item $LocalKeyProps (Join-Path $TargetDir "android/key.properties") -Force
        }

        Push-Location $TargetDir
        try {
            Write-Host "Running flutter pub get in $TargetDir..." -ForegroundColor Cyan
            Invoke-CheckedCommand -FilePath "flutter" -Arguments @("pub", "get")
        } finally {
            Pop-Location
        }

        Write-Host "`nWorktree pronto: $TargetDir" -ForegroundColor Green
        Write-Host "Aprilo in Antigravity (o usa New Worktree Mode puntando a questo branch)." -ForegroundColor Yellow
    }

    "list" {
        Invoke-CheckedCommand -FilePath "git" -Arguments @("worktree", "list")
    }

    "remove" {
        if (-not $Branch) { throw "Specifica il branch da rimuovere: .\tool\wt.ps1 remove f0/docs-ci" }
        $Slug = Get-Slug $Branch
        $TargetDir = Join-Path $WtRoot $Slug
        Invoke-CheckedCommand -FilePath "git" -Arguments @("worktree", "remove", $TargetDir)
        Write-Host "Worktree rimosso: $TargetDir (il branch '$Branch' esiste ancora in locale; usa 'git branch -d $Branch' dopo il merge)." -ForegroundColor Green
    }

    "prune" {
        Invoke-CheckedCommand -FilePath "git" -Arguments @("worktree", "prune", "-v")
    }
}
