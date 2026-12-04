#Requires -Version 7.0
<#
.SYNOPSIS
    No-PowerShell precheck tests for MICPE-Setup (new repo, 2026-12-04).

.DESCRIPTION
    No shipped boot.wim has powershell.exe, so the installer must work
    without it: CheckTarget falls back to CheckTarget.cmd (pure batch:
    dism.exe for the index, fsutil.exe for free space) and the target
    disk pick is Pick-TargetDisk.cmd (fsutil.exe, no Get-PSDrive).
    Batch files cannot run on this Linux host, so these are static
    assertions on the shipped files plus the .wcs wiring -- the same
    "static text match" approach tests/Image23H2.Tests.ps1 uses for
    things that only run on Windows. A runtime failure of a missing
    helper would surface only after a multi-hour build, so the file
    existence and the wiring are asserted here, not just assumed.
#>

BeforeAll {
    $root = "$PSScriptRoot/.."
    $wcs = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
    $check = Get-Content "$root/src/installer/CheckTarget.cmd" -Raw
    $pick = Get-Content "$root/src/installer/Pick-TargetDisk.cmd" -Raw
}

Describe 'CheckTarget.cmd (no-PowerShell precheck)' {
    It 'exists and is pure ASCII with CRLF line endings' {
        $bytes = [System.IO.File]::ReadAllBytes("$root/src/installer/CheckTarget.cmd")
        ($bytes | Where-Object { $_ -ge 128 }).Count | Should -Be 0
        $text = [System.IO.File]::ReadAllText("$root/src/installer/CheckTarget.cmd")
        $text | Should -Match "`r`n"
    }

    It 'resolves the index with dism.exe /Get-WimInfo' {
        $check | Should -Match 'dism\.exe /English /Get-WimInfo'
        $check | Should -Match 'Index :'
        $check | Should -Match 'Name :'
        $check | Should -Match 'Size :'
    }

    It 'reads free space with fsutil.exe, never calls powershell.exe' {
        $check | Should -Match 'fsutil volume diskfree'
        # The header comment names powershell.exe (what this replaces); the
        # executable code must never call it.
        $code = ($check -split "`r?`n" | Where-Object { $_ -notmatch '^\s*rem\b' }) -join "`n"
        $code | Should -Not -Match 'powershell'
    }

    It 'writes the same four-line verdict file the .wcs reads back' {
        $check | Should -Match 'checktarget\.txt'
        $check | Should -Match 'TARGET_IS_IMAGE'
        $check | Should -Match 'TARGET_IS_PE'
        $check | Should -Match 'NO_SPACE'
        $check | Should -Match 'NO_WIM'
    }

    It 'exits at once when the verdict file already exists (PowerShell wins)' {
        $check | Should -Match 'if exist "%OUT%" exit /b 0'
    }

    It 'fails closed when fsutil or dism cannot run' {
        $check | Should -Match 'CHECK_FAILED'
        $check | Should -Match 'Cannot read free space'
        $check | Should -Match 'dism\.exe /Get-WimInfo failed'
    }
}

Describe 'Pick-TargetDisk.cmd (no-PowerShell disk pick)' {
    It 'exists and is pure ASCII with CRLF line endings' {
        $bytes = [System.IO.File]::ReadAllBytes("$root/src/installer/Pick-TargetDisk.cmd")
        ($bytes | Where-Object { $_ -ge 128 }).Count | Should -Be 0
        $text = [System.IO.File]::ReadAllText("$root/src/installer/Pick-TargetDisk.cmd")
        $text | Should -Match "`r`n"
    }

    It 'picks the largest free volume with fsutil.exe, never calls powershell.exe' {
        $pick | Should -Match 'fsutil volume diskfree'
        # The header comment names powershell.exe (what this replaces); the
        # executable code must never call it.
        $code = ($pick -split "`r?`n" | Where-Object { $_ -notmatch '^\s*rem\b' }) -join "`n"
        $code | Should -Not -Match 'powershell'
        $code | Should -Not -Match 'Get-PSDrive'
    }

    It 'excludes the source drive, the PE drive and an optional extra root' {
        $pick | Should -Match 'SourceLetter'
        $pick | Should -Match 'PeLetter'
        $pick | Should -Match 'ExcludeRoot'
    }

    It 'prints one letter, or nothing when no volume qualifies' {
        $pick | Should -Match 'if defined BEST echo'
    }
}

Describe 'wcs wiring for the no-PowerShell path' {
    It 'CheckTarget falls back to CheckTarget.cmd after the PowerShell attempt' {
        $wcs | Should -Match 'CheckTarget\.cmd'
        $wcs | Should -Match 'Test-DeployPrecheck'
        $wcs.IndexOf('CheckTarget.cmd') | Should -BeGreaterThan $wcs.IndexOf('Test-DeployPrecheck')
    }

    It 'keeps the guarded PowerShell call for PEs that do have it' {
        $wcs | Should -Match 'IFEX "%SystemRoot%\\System32\\WindowsPowerShell\\v1\.0\\powershell\.exe"'
    }

    It 'calls powershell.exe nowhere else' {
        $calls = @([regex]::Matches($wcs, 'powershell\.exe'))
        $calls.Count | Should -Be 2 -Because 'one IFEX guard path check plus one EXEC call'
    }

    It 'the confirm text tells the truth about formatting' {
        $wcs | Should -Match 'IFEX %格式化系统分区\.Check%=1,MESS 将把 %Source1_Name% 安装到 %TargetDrive%:\\，该分区将被格式化。'
        $wcs | Should -Match 'IFEX %格式化系统分区\.Check%=0,MESS 将把 %Source1_Name% 安装到 %TargetDrive%:\\（保留现有分区，不格式化）。'
    }
}

Describe 'OEM checkbox deletion (user decision 2026-11-17 23:43)' {
    It 'the wcs no longer shows a "写入 OEM 信息" checkbox' {
        $wcs | Should -Not -Match 'CHEK 写入 OEM 信息'
        $wcs | Should -Not -Match '写入 OEM 信息\.Check'
        $wcs | Should -Not -Match 'WriteOemInfo'
    }

    It 'the lang file no longer carries the OEM string' {
        $lang = Get-Content "$root/src/installer/lang/zh-CN.txt" -Raw
        $lang | Should -Not -Match 'CheckOem'
        $lang | Should -Not -Match '写入 OEM 信息'
    }

    It 'the wcs note records why it was deleted' {
        $wcs | Should -Match 'the checkbox was deleted on 2026-12-04'
        $wcs | Should -Match '2026-11-17'
    }
}
