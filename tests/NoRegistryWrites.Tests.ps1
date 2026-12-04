#Requires -Version 7.0
<#
.SYNOPSIS
    No registry writes from PE runtime files (user decision 2026-11-17 23:43).

.DESCRIPTION
    "一切注册表导入必须在 Action CI 挂载导入，禁止进 PE 后再导入。"
    In the MIC-PE repo this rule was enforced by
    tests/Registry.Tests.ps1, which also tested the build-time registry
    machinery (Registry.ps1, Uwp.ps1, .reg patch files). That machinery
    stays in MIC-PE and is not ported here; this file carries the rule
    itself into the installer repo as a blanket scan over every file
    that runs inside PE: no `reg add`, no `reg import`, no `regedit`,
    no .reg file shipped or referenced.
#>

BeforeAll {
    $root = "$PSScriptRoot/.."
    $script:peFiles = @(Get-ChildItem -LiteralPath "$root/src" -Recurse -File |
        Where-Object { $_.Extension -in '.ps1', '.wcs', '.cmd', '.ini', '.txt' })
}

Describe 'no PE runtime file writes the registry' {
    It 'no PE runtime file runs reg add, reg import or regedit' {
        foreach ($file in $script:peFiles) {
            $text = Get-Content -LiteralPath $file.FullName -Raw
            $text | Should -Not -Match '(?m)^\s*reg\.exe\s+(add|import)\b' -Because "$($file.FullName) runs inside PE and must never write registry values"
            $text | Should -Not -Match '\breg\s+add\b' -Because "$($file.FullName) runs inside PE and must never write registry values"
            $text | Should -Not -Match '\breg\s+import\b' -Because "$($file.FullName) runs inside PE and must never import a .reg file"
            $text | Should -Not -Match 'regedit' -Because "$($file.FullName) runs inside PE and must never invoke regedit"
        }
    }

    It 'no .reg file is shipped or referenced by the installer' {
        $regs = @(Get-ChildItem -LiteralPath "$root/src" -Recurse -Filter '*.reg' -File)
        $regs.Count | Should -Be 0
        foreach ($file in $script:peFiles) {
            $text = Get-Content -LiteralPath $file.FullName -Raw
            $text | Should -Not -Match '\.reg\b' -Because "$($file.FullName) must not reference a .reg file"
        }
    }

    It 'the installer never writes OEM registry values at runtime' {
        foreach ($file in $script:peFiles) {
            $text = Get-Content -LiteralPath $file.FullName -Raw
            $text | Should -Not -Match 'WriteOemInfo' -Because 'the OEM write was withdrawn; the checkbox is deleted'
            $text | Should -Not -Match 'OEMInformation' -Because 'OEM values are branded at build time, never in PE'
        }
    }
}
