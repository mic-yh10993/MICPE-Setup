@echo off
rem Pick-TargetDisk.cmd -- pick a deploy target disk without PowerShell.
rem
rem The CI probe (MIC-PE src/ci/probe.cmd) used to pick the target disk
rem with `powershell.exe Get-PSDrive`, but no shipped boot.wim has
rem powershell.exe. This helper does the same pick with fsutil.exe,
rem which ships in every WinPE: the volume with the most free space,
rem excluding the source drive, the PE drive and one optional extra root.
rem
rem Usage:
rem   Pick-TargetDisk.cmd <SourceLetter> <PeLetter> [ExcludeRoot]
rem
rem   SourceLetter  drive letter holding the image, e.g. D
rem   PeLetter      drive letter of the running PE, e.g. X
rem   ExcludeRoot   optional extra root to exclude, e.g. Z:\ (matched by
rem                 its drive letter)
rem
rem Prints one drive letter, or nothing when no volume qualifies (a
rem volume with less than 1 MB free never qualifies). Callers capture
rem it with: for /f %%T in ('call Pick-TargetDisk.cmd D X') do set TARGET=%%T
rem
rem Notes and limits:
rem - Free space is read from the FIRST line of `fsutil volume diskfree`
rem   output (the number after the colon), not by matching the label:
rem   the label is localized on a zh-CN PE, the line order is not.
rem - fsutil.exe must exist in the PE (standard System32 tool). A volume
rem   fsutil cannot read is skipped, not picked.

setlocal EnableDelayedExpansion
set "SRC=%~1"
set "PE=%~2"
set "EX=%~3"
set "EXLET="
if not "%EX%"=="" set "EXLET=%EX:~0,1%"
set "BEST="
set /a BEST_MB=-1
for %%L in (C D E F G H I J K L M N O P Q R S T U V W X Y Z) do (
    set "SKIP="
    if /i "%%L"=="%SRC%" set "SKIP=1"
    if /i "%%L"=="%PE%" set "SKIP=1"
    if /i "%%L"=="!EXLET!" set "SKIP=1"
    if not defined SKIP if exist %%L:\ (
        fsutil volume diskfree %%L: > "%TEMP%\micpe-diskfree.txt" 2>nul
        if not errorlevel 1 (
            set "LINE="
            set /p LINE=< "%TEMP%\micpe-diskfree.txt"
            set "FREE="
            for /f "tokens=1,* delims=:" %%A in ("!LINE!") do set "FREE=%%B"
            set "MB="
            if not "!FREE!"=="" (
                for /f "tokens=*" %%V in ("!FREE!") do set "MB=%%V"
                set "MB=!MB:~0,-6!"
                if "!MB!"=="" set "MB=0"
                echo !MB!| findstr /R "^[0-9][0-9]*$" >nul
                if not errorlevel 1 (
                    set /a MB=!MB! 2>nul
                    if !MB! GTR 0 if !MB! GTR !BEST_MB! (
                        set "BEST_MB=!MB!"
                        set "BEST=%%L"
                    )
                )
            )
        )
    )
)
del /f /q "%TEMP%\micpe-diskfree.txt" 2>nul
if defined BEST echo !BEST!
endlocal
exit /b 0
