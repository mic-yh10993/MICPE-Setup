BeforeAll {
    . "$PSScriptRoot/../src/build/lib/Common.ps1"
    . "$PSScriptRoot/../src/installer/Deploy.ps1"
}

Describe 'Select-DefaultIndex' {
    It 'picks exact name match' {
        $ix = @(
            [pscustomobject]@{ Index = 1; Name = 'Windows 11 家庭版' },
            [pscustomobject]@{ Index = 2; Name = 'MICPE 定制系统 v1' }
        )
        Select-DefaultIndex -Indexes $ix -DisplayName 'MICPE 定制系统 v1' | Should -Be 2
    }

    It 'picks a name containing the display name when there is no exact match' {
        $ix = @(
            [pscustomobject]@{ Index = 1; Name = 'Windows 11 家庭版' },
            [pscustomobject]@{ Index = 2; Name = 'MICPE 定制系统 v1 专业版' }
        )
        Select-DefaultIndex -Indexes $ix -DisplayName 'MICPE 定制系统 v1' | Should -Be 2
    }

    It 'falls back to first when nothing matches' {
        $ix = @([pscustomobject]@{ Index = 3; Name = 'A' }, [pscustomobject]@{ Index = 7; Name = 'B' })
        Select-DefaultIndex -Indexes $ix -DisplayName 'nothing' | Should -Be 3
    }

    It 'throws when there are no indexes at all' {
        { Select-DefaultIndex -Indexes @() -DisplayName 'x' } | Should -Throw
    }
}

Describe 'Test-TargetSpace' {
    It 'requires 15 percent headroom over reported size' {
        $r = Test-TargetSpace -RequiredBytes 1000 -AvailableBytes 1100
        $r.Ok | Should -BeFalse
        $r.Required | Should -Be 1150
    }

    It 'passes with enough room' {
        (Test-TargetSpace -RequiredBytes 1000 -AvailableBytes 2000).Ok | Should -BeTrue
    }

    It 'passes exactly at the headroom boundary' {
        (Test-TargetSpace -RequiredBytes 1000 -AvailableBytes 1150).Ok | Should -BeTrue
    }
}

Describe 'Test-TargetSafety' {
    It 'refuses when target equals the image volume' {
        $r = Test-TargetSafety -TargetRoot 'D:\' -ImageRoot 'D:\' -PeRoot 'X:\'
        $r.Ok | Should -BeFalse
        $r.Reason | Should -Match '镜像'
    }

    It 'refuses when target is the running PE volume' {
        $r = Test-TargetSafety -TargetRoot 'X:\' -ImageRoot 'D:\' -PeRoot 'X:\'
        $r.Ok | Should -BeFalse
        $r.Reason | Should -Match 'PE'
    }

    It 'allows a normal target' {
        (Test-TargetSafety -TargetRoot 'C:\' -ImageRoot 'D:\' -PeRoot 'X:\').Ok | Should -BeTrue
    }

    It 'refuses a target that is not a volume root' {
        $r = Test-TargetSafety -TargetRoot 'C:\Windows' -ImageRoot 'D:\' -PeRoot 'X:\'
        $r.Ok | Should -BeFalse
    }

    It 'compares roots case-insensitively' {
        (Test-TargetSafety -TargetRoot 'd:\' -ImageRoot 'D:\' -PeRoot 'X:\').Ok | Should -BeFalse
    }
}

Describe 'ConvertFrom-WimInfoOutput' {
    It 'parses dism.exe /Get-WimInfo output into indexes' {
        # Sample format verified against Microsoft Learn: DISM prints
        # 'Index : N' (space before the colon) and the size as
        # 'Size : 14,747,431,455 bytes' with thousands separators.
        $lines = @(
            'Deployment Image Servicing and Management tool',
            'Version: 10.0.14393.0',
            'Details for image : F:\sources\install.esd',
            'Index : 1',
            'Name : Windows 10 Pro',
            'Description : Windows 10 Pro',
            'Size : 14,747,431,455 bytes',
            'WIM Bootable : No',
            'Architecture : x64',
            'Index : 2',
            'Name : MICPE 定制系统 v1',
            'Description : Custom image',
            'Size : 9,876,543,210 bytes'
        )
        $ix = ConvertFrom-WimInfoOutput -Lines $lines
        $ix.Count | Should -Be 2
        $ix[0].Index | Should -Be 1
        $ix[0].Name | Should -Be 'Windows 10 Pro'
        $ix[0].SizeBytes | Should -Be 14747431455
        $ix[1].Index | Should -Be 2
        $ix[1].Description | Should -Be 'Custom image'
        $ix[1].SizeBytes | Should -Be 9876543210
    }

    It 'returns an empty array for output without indexes' {
        (ConvertFrom-WimInfoOutput -Lines @('nothing here')).Count | Should -Be 0
    }
}

Describe 'Get-WimIndexes' {
    It 'throws when the wim file is missing' {
        { Get-WimIndexes -WimPath '/no/such/install.wim' } | Should -Throw
    }

    It 'parses a successful dism run into indexes' {
        # Regression: Get-WimIndexes pipes DISM through Out-String, whose
        # trailing newline splits into a trailing '' element; without
        # [AllowEmptyString] on -Lines every successful run died in
        # parameter binding before any index was parsed. No earlier test
        # ever ran this success path (only the failure paths were covered).
        $wim = Join-Path ([System.IO.Path]::GetTempPath()) "fake-$(Get-Random).wim"
        Set-Content -LiteralPath $wim -Value 'fake'
        $ix = Get-WimIndexes -WimPath $wim -DismPath (Join-Path $PSScriptRoot 'Fake-Dism.ps1')
        $ix.Count | Should -Be 2
        $ix[0].Index | Should -Be 1
        $ix[0].Name | Should -Be 'Windows 10 Pro'
        $ix[0].SizeBytes | Should -Be 14747431455
        $ix[1].Index | Should -Be 2
        $ix[1].Name | Should -Be 'MICPE 定制系统 v1'
    }

    It 'throws when dism exits non-zero' {
        $wim = Join-Path ([System.IO.Path]::GetTempPath()) "fake-$(Get-Random).wim"
        Set-Content -LiteralPath $wim -Value 'fake'
        # 'false' is a real command on Linux that always exits 1.
        { Get-WimIndexes -WimPath $wim -DismPath 'false' } | Should -Throw
    }

    It 'still accepts the old -WimlibPath spelling as an alias' {
        $wim = Join-Path ([System.IO.Path]::GetTempPath()) "fake-$(Get-Random).wim"
        Set-Content -LiteralPath $wim -Value 'fake'
        { Get-WimIndexes -WimPath $wim -WimlibPath 'false' } | Should -Throw
    }
}

Describe 'Invoke-Deploy command sequence' {
    It 'unmounts, formats NTFS, then applies the selected index' {
        $wim = Join-Path ([System.IO.Path]::GetTempPath()) "fake-$(Get-Random).wim"
        Set-Content -LiteralPath $wim -Value 'fake'
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $runner = {
            param($exe, $arguments)
            $script:calls.Add("$exe $($arguments -join ' ')")
            return 0
        }
        $code = Invoke-Deploy -WimPath $wim -Index 2 -TargetRoot 'C:\' -CommandRunner $runner
        $code | Should -Be 0
        $script:calls.Count | Should -Be 3
        $script:calls[0] | Should -Match 'mountvol'
        $script:calls[1] | Should -Match 'format\.com C: /FS:NTFS /Q /Y'
        $script:calls[2] | Should -Match 'dism\.exe /English /Apply-Image'
        $script:calls[2] | Should -Match '/Index:2'
        $script:calls[2] | Should -Match '/ApplyDir:C:\\'
    }

    It 'throws when format fails instead of applying anyway' {
        $wim = Join-Path ([System.IO.Path]::GetTempPath()) "fake-$(Get-Random).wim"
        Set-Content -LiteralPath $wim -Value 'fake'
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $runner = {
            param($exe, $arguments)
            $script:calls.Add($exe)
            if ($exe -match 'format') { return 1 }
            return 0
        }
        { Invoke-Deploy -WimPath $wim -Index 1 -TargetRoot 'C:\' -CommandRunner $runner } | Should -Throw
        $script:calls -notcontains 'dism.exe' | Should -BeTrue
    }
}

Describe 'Repair-Boot' {
    It 'calls bcdboot with UEFI and BIOS flags' {
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $runner = {
            param($exe, $arguments)
            $script:calls.Add("$exe $($arguments -join ' ')")
            return 0
        }
        $code = Repair-Boot -TargetRoot 'C:\' -BootRoot 'S:\' -CommandRunner $runner
        $code | Should -Be 0
        $script:calls.Count | Should -Be 1
        $script:calls[0] | Should -Match 'bcdboot'
        $script:calls[0] | Should -Match 'C:\\Windows /s S:\\ /f ALL'
    }

    It 'defaults the boot volume to the target volume' {
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $runner = {
            param($exe, $arguments)
            $script:calls.Add("$exe $($arguments -join ' ')")
            return 0
        }
        Repair-Boot -TargetRoot 'C:\' -CommandRunner $runner | Out-Null
        $script:calls[0] | Should -Match '/s C:\\'
    }
}

Describe 'Test-DeployPrecheck' {
    BeforeAll {
        $script:fakeDism = Join-Path $PSScriptRoot 'Fake-Dism.ps1'
    }

    BeforeEach {
        $script:wim = Join-Path ([System.IO.Path]::GetTempPath()) "precheck-$(Get-Random).wim"
        Set-Content -LiteralPath $script:wim -Value 'fake'
        $env:MICPE_FAKE_DISM_FAIL = ''
        $env:MICPE_FAKE_DISM_MODE = ''
    }

    AfterEach {
        $env:MICPE_FAKE_DISM_FAIL = ''
        $env:MICPE_FAKE_DISM_MODE = ''
    }

    It 'refuses the image volume before touching dism' {
        # 'false' would fail if dism were ever called: safety short-circuits it.
        $r = Test-DeployPrecheck -WimPath $script:wim -TargetRoot 'D:\' `
            -ImageRoot 'D:\' -PeRoot 'X:\' -DismPath 'false'
        $r.Ok | Should -BeFalse
        $r.Code | Should -Be 'TARGET_IS_IMAGE'
        $r.Reason | Should -Match '镜像'
    }

    It 'refuses the running PE volume' {
        $r = Test-DeployPrecheck -WimPath $script:wim -TargetRoot 'X:\' `
            -ImageRoot 'D:\' -PeRoot 'X:\' -DismPath 'false'
        $r.Ok | Should -BeFalse
        $r.Code | Should -Be 'TARGET_IS_PE'
        $r.Reason | Should -Match 'PE'
    }

    It 'refuses a target that is not a volume root' {
        $r = Test-DeployPrecheck -WimPath $script:wim -TargetRoot 'C:\Windows' `
            -ImageRoot 'D:\' -PeRoot 'X:\' -DismPath 'false'
        $r.Ok | Should -BeFalse
        $r.Code | Should -Be 'BAD_TARGET'
    }

    It 'reports a missing wim as a failed check, not a throw' {
        $r = Test-DeployPrecheck -WimPath '/no/such/install.wim' -TargetRoot 'C:\' `
            -ImageRoot 'D:\' -PeRoot 'X:\' -DismPath $script:fakeDism
        $r.Ok | Should -BeFalse
        $r.Code | Should -Be 'NO_WIM'
    }

    It 'reports a dism failure as a failed check, not a throw' {
        $env:MICPE_FAKE_DISM_FAIL = '1'
        $r = Test-DeployPrecheck -WimPath $script:wim -TargetRoot 'C:\' `
            -ImageRoot 'D:\' -PeRoot 'X:\' -DismPath $script:fakeDism
        $r.Ok | Should -BeFalse
        $r.Code | Should -Be 'CHECK_FAILED'
        $r.Reason | Should -Match '无法校验'
    }

    It 'picks the install.mic name match and enforces the 1.15 space rule' {
        # Index 2 is 9,876,543,210 bytes; 1.15x is 11,358,024,642, so
        # 1 GB free must fail with concrete GB figures in the reason.
        $r = Test-DeployPrecheck -WimPath $script:wim -DisplayName 'MICPE 定制系统 v1' `
            -TargetRoot 'C:\' -ImageRoot 'D:\' -PeRoot 'X:\' `
            -AvailableBytes 1GB -DismPath $script:fakeDism
        $r.Index | Should -Be 2
        $r.Ok | Should -BeFalse
        $r.Code | Should -Be 'NO_SPACE'
        $r.Reason | Should -Match '空间不足'
        $r.Reason | Should -Match 'GB'
    }

    It 'passes with enough room and defaults to the first index' {
        $r = Test-DeployPrecheck -WimPath $script:wim -TargetRoot 'C:\' `
            -ImageRoot 'D:\' -PeRoot 'X:\' `
            -AvailableBytes 20GB -DismPath $script:fakeDism
        $r.Index | Should -Be 1
        $r.Ok | Should -BeTrue
        $r.Code | Should -Be 'OK'
        $r.Reason | Should -Be ''
    }

    It 'writes the four-line verdict file the .wcs reads back' {
        $out = Join-Path ([System.IO.Path]::GetTempPath()) "verdict-$(Get-Random).txt"
        $r = Test-DeployPrecheck -WimPath $script:wim -TargetRoot 'C:\' `
            -ImageRoot 'D:\' -PeRoot 'X:\' `
            -AvailableBytes 20GB -DismPath $script:fakeDism -OutFile $out
        $r.Ok | Should -BeTrue
        $lines = Get-Content -LiteralPath $out
        $lines.Count | Should -Be 4
        $lines[0] | Should -Be '1'
        $lines[1] | Should -Be '1'
        $lines[2] | Should -Be 'OK'
        $lines[3] | Should -Be ''

        $r = Test-DeployPrecheck -WimPath $script:wim -DisplayName 'MICPE 定制系统 v1' `
            -TargetRoot 'C:\' -ImageRoot 'D:\' -PeRoot 'X:\' `
            -AvailableBytes 1GB -DismPath $script:fakeDism -OutFile $out
        $r.Ok | Should -BeFalse
        $lines = Get-Content -LiteralPath $out
        $lines[0] | Should -Be '2'
        $lines[1] | Should -Be '0'
        $lines[2] | Should -Be 'NO_SPACE'
        $lines[3] | Should -Match '空间不足'
    }
}
