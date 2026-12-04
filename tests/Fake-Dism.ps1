# Fake dism.exe for Pester: prints canned `dism.exe /English /Get-WimInfo`
# output for the Deploy precheck tests. Invoked via -DismPath; never touches
# a real image.
#
# Env:
#   MICPE_FAKE_DISM_FAIL=1          exit 1 (simulates a dism failure).
#   MICPE_FAKE_DISM_MODE=empty      print nothing (no indexes found).
$ErrorActionPreference = 'Stop'

if ($env:MICPE_FAKE_DISM_FAIL -eq '1') {
    Write-Output 'DISM failed'
    $global:LASTEXITCODE = 1
    return
}

if ($env:MICPE_FAKE_DISM_MODE -eq 'empty') {
    $global:LASTEXITCODE = 0
    return
}

# Same sample as the ConvertFrom-WimInfoOutput test: two indexes, the
# second one named after the install.mic display name.
@(
    'Deployment Image Servicing and Management tool',
    'Version: 10.0.14393.0',
    'Details for image : F:\sources\install.esd',
    'Index : 1',
    'Name : Windows 10 Pro',
    'Description : Windows 10 Pro',
    'Size : 14,747,431,455 bytes',
    'Index : 2',
    'Name : MICPE 定制系统 v1',
    'Description : Custom image',
    'Size : 9,876,543,210 bytes'
) | Write-Output
$global:LASTEXITCODE = 0
