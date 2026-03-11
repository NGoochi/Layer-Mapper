@echo off
setlocal EnableDelayedExpansion

echo.
echo  ============================================
echo   Event Layer Mapper - Installer
echo   AutoCAD 2026 Plugin
echo  ============================================
echo.

:: Target directory for AutoCAD plugin bundles
set "TARGET=%APPDATA%\Autodesk\ApplicationPlugins\EventLayerMapper.bundle"

:: Check if already installed
if exist "%TARGET%" (
    echo  [!] An existing installation was found.
    echo.
    set /p "OVERWRITE=  Overwrite existing installation? (Y/N): "
    if /i not "!OVERWRITE!"=="Y" (
        echo  Cancelled.
        goto :END
    )
    echo  Removing old installation...
    rmdir /s /q "%TARGET%"
    echo.
)

:: Find the bundle folder relative to this script
set "SOURCE=%~dp0EventLayerMapper.bundle"

if not exist "%SOURCE%\PackageContents.xml" (
    echo  [ERROR] Cannot find EventLayerMapper.bundle next to this script.
    echo          Make sure Install.bat is next to the
    echo          EventLayerMapper.bundle folder.
    goto :END
)

:: Ensure ApplicationPlugins directory exists
if not exist "%APPDATA%\Autodesk\ApplicationPlugins" (
    mkdir "%APPDATA%\Autodesk\ApplicationPlugins"
)

:: Copy the bundle
echo  Installing to:
echo    %TARGET%
echo.
xcopy /E /I /Y /Q "%SOURCE%" "%TARGET%"

if !ERRORLEVEL! neq 0 (
    echo.
    echo  [ERROR] Copy failed. Try running as Administrator.
    goto :END
)

echo.
echo  [OK] Installation complete!
echo.
echo  ============================================
echo   HOW TO USE:
echo.
echo     1. Close AutoCAD if it's running
echo     2. Open AutoCAD 2026
echo     3. Type  ELM  and press Enter
echo     4. The Event Layer Mapper palette
echo        will appear on the right side
echo     5. Dock it wherever you like -
echo        it will remember its position
echo.
echo   To uninstall later, run Uninstall.bat
echo  ============================================
echo.

:END
echo.
pause
