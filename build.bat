@echo off
REM ===========================================================================
REM  build.bat - assemble and link the raycaster with the course toolchain
REM              (MASM 6.11 + Incremental Linker 5.10, from the "windbg" folder)
REM
REM  Usage:
REM    build.bat          build only
REM    build.bat run      build, then run build\raycaster.exe
REM
REM  Toolchain location:
REM    Set the KIT variable below, or set an environment variable KIT
REM    before running. KIT must contain ML.EXE, LINK.EXE, Irvine32.inc,
REM    Irvine32.lib, Kernel32.lib and User32.lib.
REM ===========================================================================
setlocal

REM ---- find the toolchain: KIT env var first, then search upward ----
if not "%KIT%"=="" if exist "%KIT%\ML.EXE" goto kit_found
for %%D in ("%~dp0..\windbg\windbg" "%~dp0..\..\windbg\windbg" "%~dp0..\..\..\windbg\windbg" "%~dp0..\windbg" "%~dp0..\..\windbg" "%~dp0windbg\windbg" "%~dp0windbg") do (
    if exist "%%~D\ML.EXE" (
        set "KIT=%%~fD"
        goto kit_found
    )
)
echo [ERROR] Cannot find the course toolchain (ML.EXE).
echo         Put this project next to the windbg folder, or edit KIT in build.bat:
echo         set "KIT=D:\path\to\windbg\windbg"
goto fail

:kit_found
echo [KIT] %KIT%

set "PATH=%KIT%;%PATH%"
cd /d "%~dp0"
if not exist build mkdir build

REM ---- assemble every module (order does not matter) ----
set MODULES=data level main gdi draw game render textures effects
for %%M in (%MODULES%) do (
    echo [ASM] src\%%M.asm
    ML /nologo /c /coff /Zi /Iinclude /I"%KIT%" /Fobuild\%%M.obj /Flbuild\%%M.lst src\%%M.asm
    if errorlevel 1 goto fail
)

REM ---- link ----
echo [LINK] build\raycaster.exe
LINK /NOLOGO /INCREMENTAL:no /DEBUG /SUBSYSTEM:console /ENTRY:start /OUT:build\raycaster.exe build\data.obj build\level.obj build\main.obj build\gdi.obj build\draw.obj build\game.obj build\render.obj build\textures.obj build\effects.obj "%KIT%\Kernel32.lib" "%KIT%\Irvine32.lib" "%KIT%\User32.lib"
if errorlevel 1 goto fail

echo.
echo [OK] build\raycaster.exe
if /i "%~1"=="run" start "" "build\raycaster.exe"
goto end

:fail
echo.
echo [FAILED] see messages above
if "%~1"=="" pause
endlocal
exit /b 1

:end
if "%~1"=="" pause
endlocal
exit /b 0
