BeforeAll {
    $root = "$PSScriptRoot/.."
}

Describe 'installer assets' {
    It 'wcs exists and declares the auto switch' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match '-auto'
        $w | Should -Match 'install\.mic'
    }

    It 'wcs opens DiskGenius for the partition button' {
        (Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw) | Should -Match 'DiskGenius\.exe'
    }

    It 'wcs offers the two unattend templates and is opt-in' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match 'Win10_x64\.xml'
        $w | Should -Match 'Win7-11-Select\.xml'
        $w | Should -Match '无人值守\.Check=0'
    }

    It 'PECMD.INI launches the installer only when a source was found' {
        $p = Get-Content "$root/src/shell/PECMD.INI" -Raw
        $p | Should -Match 'MICPE-Setup'
        $p | Should -Match 'IFEX'
    }

    It 'ini points logs and DiskGenius at the MICPE paths' {
        $i = Get-Content "$root/src/installer/MICPE-Setup.ini" -Raw
        $i | Should -Match 'LogDir=X:\\Program Files\\MICPE\\logs'
        $i | Should -Match 'DiskGenius=X:\\Program Files\\DiskGenius\.exe'
    }

    It 'wcs declares the cli discover and deploy modes for the probe' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match '-cli'
        $w | Should -Match '-discoveronly'
        $w | Should -Match '-deploy'
        $w | Should -Match 'installer_scan=1'
        $w | Should -Match 'installer_deploy=1'
    }

    It 'wcs checks target safety before deploying' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match 'CheckTarget'
        $w | Should -Match 'format\.com'
        $w | Should -Match 'bcdboot'
    }

    It 'wcs is a single 760x520 window per the spec layout' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match '@this\.W=760'
        $w | Should -Match '@this\.H=520'
        $w | Should -Match '开始安装'
    }

    It 'wcs reports a marker volume with a missing image instead of falling through' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match 'BrokenSources'
        $w | Should -Match '标记存在但映像缺失'
    }

    It 'wcs writes the source path and the real source kind for the deploy step' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match 'installer_path=%Source1_Path%'
        $w | Should -Match 'installer_source=marker'
        $w | Should -Match 'installer_source=fallback'
        $w | Should -Match 'Source1_Marker'
    }

    It 'wcs resolves the default index and enforces the precheck in CheckTarget' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match 'Test-DeployPrecheck'
        $w | Should -Match 'checktarget\.txt'
        $w | Should -Match 'READ %SystemDrive%\\checktarget\.txt,1,VerIndex'
        $w | Should -Match 'READ %SystemDrive%\\checktarget\.txt,2,TargetOk'
        $w | Should -Not -Match 'verindex\.txt'
    }

    It 'wcs dot-sources Common.ps1 before Deploy.ps1 in the precheck call' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match "\. '%SetupDir%\\Common\.ps1'; \. '%SetupDir%\\Deploy\.ps1'"
    }

    It 'wcs fails closed when the precheck never runs' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match 'ENVI TargetOk=0'
        $w | Should -Match '未能校验目标分区'
    }

    It 'wcs defaults the boot drive to the target drive with a colon before bcdboot' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match 'IFEX %BootDrive%=,ENVI BootDrive=%TargetDrive%:'
    }

    It 'wcs honors the format and boot checkboxes instead of always running them' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match '格式化系统分区\.Check%=1'
        $w | Should -Match '自动修复引导\.Check%=1'
    }

    It 'wcs honors the -auto image path instead of ignoring it' {
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        $w | Should -Match 'ApplyAutoImage'
        $w | Should -Match 'Source1_Path=%AutoImage%'
    }

    It 'wcs has balanced SUB/END blocks' {
        $lines = Get-Content "$root/src/installer/MICPE-Setup.wcs"
        $subs = @($lines | Where-Object { $_ -match '^SUB ' }).Count
        $ends = @($lines | Where-Object { $_ -match '^END$' }).Count
        $subs | Should -BeGreaterThan 0
        $ends | Should -Be $subs
    }

    It 'lang file carries the same user-visible strings as the wcs' {
        $lang = Get-Content "$root/src/installer/lang/zh-CN.txt" -Raw
        $w = Get-Content "$root/src/installer/MICPE-Setup.wcs" -Raw
        foreach ($s in 'MICPE 一键装机', '更换镜像', '重新扫描', '分区', '开始安装') {
            $lang | Should -Match ([regex]::Escape($s)) -Because "lang must carry $s"
            $w | Should -Match ([regex]::Escape($s)) -Because "wcs must show $s"
        }
    }

    It 'PECMD.INI scans for a source only after probe.cmd has run' {
        $p = Get-Content "$root/src/shell/PECMD.INI" -Raw
        $p.IndexOf('probe.cmd') | Should -BeLessThan $p.IndexOf('MICPE-Setup.wcs')
        $p | Should -Match 'MICPE_SETUP_LAUNCHED'
    }
}
