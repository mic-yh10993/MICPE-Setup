@echo off
rem CheckTarget.cmd -- no-PowerShell deploy precheck for MICPE-Setup.
rem
rem The wizard (MICPE-Setup.wcs CheckTarget) calls this when the PE has
rem no powershell.exe: the PowerShell precheck (Deploy.ps1
rem Test-DeployPrecheck) cannot run there, so this batch file does the
rem same three checks with dism.exe and fsutil.exe, both of which ship
rem in every WinPE. It writes the same four-line verdict file the .wcs
rem reads back: line 1 = image index, line 2 = 1/0, line 3 = code,
rem line 4 = reason (English here; the file stays pure ASCII so any
rem code page can read it).
rem
rem Usage:
rem   CheckTarget.cmd <WimPath> [DisplayName] <TargetRoot> <PeRoot> <OutFile>
rem
rem   WimPath     full path of the install image, e.g. D:\sources\install.wim
rem   DisplayName install.mic first line, or empty: exact name match, then
rem               name containing it, then the first index (same order as
rem               Deploy.ps1 Select-DefaultIndex).
rem   TargetRoot  target volume root, e.g. C:\
rem   PeRoot      PE volume root, e.g. X:\
rem   OutFile     verdict file to write, e.g. X:\checktarget.txt
rem
rem If the verdict file already exists, this script exits at once without
rem overwriting it: the .wcs calls it after the PowerShell attempt, so a
rem PowerShell verdict always wins. The exit code is always 0 when a
rem verdict was written; read the verdict file, not the exit code.
rem
rem Notes and limits:
rem - Space is compared in whole MB (byte counts are truncated to MB, so
rem   the 1.15 headroom rule matches Test-TargetSpace up to 1 MB of
rem   rounding plus 100 MB of slack).
rem - A display name containing '!' cannot be matched (cmd delayed
rem   expansion eats it); the first index is used instead.
rem - fsutil.exe must exist in the PE (standard System32 tool). If it
rem   does not, the precheck fails closed with CHECK_FAILED.
rem - Free space is read from the FIRST line of `fsutil volume diskfree`
rem   output (the number after the colon), not by matching the label:
rem   the label is localized on a zh-CN PE, the line order is not.
rem - dism.exe output is pinned to English with /English, so the
rem   Index / Name / Size field names are stable.

setlocal EnableDelayedExpansion
set "WIM=%~1"
set "DISPLAY=%~2"
set "TARGET=%~3"
set "PE=%~4"
set "OUT=%~5"
set "IDX=0"
set "OK=0"
set "CODE=CHECK_FAILED"
set "REASON=Precheck did not run"
if "%OUT%"=="" exit /b 2
if exist "%OUT%" exit /b 0
set "TMPW=%TEMP%\micpe-checktarget-wiminfo.txt"
set "TMPF=%TEMP%\micpe-checktarget-diskfree.txt"
del /f /q "%TMPW%" "%TMPF%" 2>nul

rem --- normalize the two roots: drop a trailing backslash ("C:\" -> "C:") ---
if "%TARGET:~-1%"=="\" set "TARGET=%TARGET:~0,-1%"
if "%PE:~-1%"=="\" set "PE=%PE:~0,-1%"

rem --- target root shape: exactly "<letter>:" ---
if "%TARGET:~1,1%" NEQ ":" goto :bad_target
if not "%TARGET:~2,1%"=="" goto :bad_target
set "TLET=%TARGET:~0,1%"
if "%WIM:~1,1%" NEQ ":" goto :check_failed
set "ILET=%WIM:~0,1%"
set "PLET=%PE:~0,1%"
if /i "%TLET%"=="%ILET%" goto :target_is_image
if /i "%TLET%"=="%PLET%" goto :target_is_pe
if not exist "%WIM%" goto :no_wim

rem --- resolve the index with dism.exe ---
dism.exe /English /Get-WimInfo /WimFile:"%WIM%" > "%TMPW%" 2>nul
if not errorlevel 1 goto :have_wiminfo
set "REASON=dism.exe /Get-WimInfo failed"
goto :check_failed
:have_wiminfo
set "FIRST=0"
set "CUR=0"
for /f "tokens=1,* delims=:" %%A in ('findstr /C:"Index :" /C:"Name :" "%TMPW%"') do (
    set "FIELD=%%A"
    set "RAW=%%B"
    set "VALUE="
    for /f "tokens=*" %%V in ("!RAW!") do set "VALUE=%%V"
    if not "!FIELD:Index=!"=="!FIELD!" (
        set /a CUR=!VALUE! 2>nul
        if "!FIRST!"=="0" set "FIRST=!CUR!"
    ) else (
        if not "!FIELD:Name=!"=="!FIELD!" if not "%DISPLAY%"=="" if "!IDX!"=="0" if "!VALUE!"=="%DISPLAY%" set "IDX=!CUR!"
    )
)
if "!IDX!"=="0" if not "%DISPLAY%"=="" (
    set "CUR=0"
    for /f "tokens=1,* delims=:" %%A in ('findstr /C:"Index :" /C:"Name :" "%TMPW%"') do (
        set "FIELD=%%A"
        set "RAW=%%B"
        set "VALUE="
        for /f "tokens=*" %%V in ("!RAW!") do set "VALUE=%%V"
        if not "!FIELD:Index=!"=="!FIELD!" (
            set /a CUR=!VALUE! 2>nul
        ) else (
            if not "!FIELD:Name=!"=="!FIELD!" if "!IDX!"=="0" (
                echo(!VALUE!| findstr /C:"%DISPLAY%" >nul
                if not errorlevel 1 set "IDX=!CUR!"
            )
        )
    )
)
if "!IDX!"=="0" set "IDX=!FIRST!"
if "!IDX!"=="0" set "REASON=No indexes found in the image"
if "!IDX!"=="0" goto :check_failed

rem --- size of the chosen index, in whole MB ---
set "CUR=0"
set "SIZE_MB="
for /f "tokens=1,* delims=:" %%A in ('findstr /C:"Index :" /C:"Size :" "%TMPW%"') do (
    set "FIELD=%%A"
    set "RAW=%%B"
    set "VALUE="
    for /f "tokens=*" %%V in ("!RAW!") do set "VALUE=%%V"
    if not "!FIELD:Index=!"=="!FIELD!" (
        set /a CUR=!VALUE! 2>nul
    ) else (
        if not "!FIELD:Size=!"=="!FIELD!" if "!CUR!"=="!IDX!" (
            set "S=!VALUE:,=!"
            set "SIZE_MB=!S:~0,-6!"
            if "!SIZE_MB!"=="" set "SIZE_MB=0"
        )
    )
)
if "!SIZE_MB!"=="" set "REASON=Image size not found for the chosen index"
if "!SIZE_MB!"=="" goto :check_failed

rem --- free space of the target volume, in whole MB ---
fsutil volume diskfree %TLET%: > "%TMPF%" 2>nul
if not errorlevel 1 goto :have_free
set "REASON=Cannot read free space of the target volume"
goto :check_failed
:have_free
set "LINE="
set /p LINE=< "%TMPF%"
set "FREE="
for /f "tokens=1,* delims=:" %%A in ("!LINE!") do set "FREE=%%B"
set "FREE_MB="
if not "!FREE!"=="" (
    for /f "tokens=*" %%V in ("!FREE!") do set "FREE_MB=%%V"
    set "FREE_MB=!FREE_MB:~0,-6!"
    if "!FREE_MB!"=="" set "FREE_MB=0"
)
if "!FREE_MB!"=="" set "REASON=Free space of the target volume not found"
if "!FREE_MB!"=="" goto :check_failed
echo !FREE_MB!| findstr /R "^[0-9][0-9]*$" >nul
if errorlevel 1 set "REASON=Free space of the target volume is not a number"
if errorlevel 1 goto :check_failed
set /a REQ_MB=!SIZE_MB! * 115 / 100 + 100 2>nul
if !FREE_MB! GEQ !REQ_MB! (
    set "OK=1"
    set "CODE=OK"
    set "REASON="
) else (
    set "CODE=NO_SPACE"
    set "REASON=Not enough space: need !REQ_MB! MB, free !FREE_MB! MB"
)
goto :write_verdict

:bad_target
set "CODE=BAD_TARGET"
set "REASON=Target is not a volume root (e.g. C:)"
goto :write_verdict

:target_is_image
set "CODE=TARGET_IS_IMAGE"
set "REASON=Target is the volume holding the image"
goto :write_verdict

:target_is_pe
set "CODE=TARGET_IS_PE"
set "REASON=Target is the running PE volume"
goto :write_verdict

:no_wim
set "CODE=NO_WIM"
set "REASON=WIM not found"
goto :write_verdict

:check_failed
set "CODE=CHECK_FAILED"
if "!REASON!"=="Precheck did not run" set "REASON=Precheck failed"
goto :write_verdict

:write_verdict
del /f /q "%TMPW%" "%TMPF%" 2>nul
> "%OUT%" echo(!IDX!
>> "%OUT%" echo(!OK!
>> "%OUT%" echo(!CODE!
>> "%OUT%" echo(!REASON!
endlocal
exit /b 0
