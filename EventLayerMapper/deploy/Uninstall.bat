@echo off
setlocal

echo.
echo  ============================================
echo   Event Layer Mapper - Uninstaller
echo  ============================================
echo.

set "TARGET=%APPDATA%\Autodesk\ApplicationPlugins\EventLayerMapper.bundle"

if not exist "%TARGET%" (
    echo  Event Layer Mapper is not installed.
    goto :END
)

echo  Found installation at:
echo    %TARGET%
echo.
set /p CONFIRM="  Remove? (Y/N): "
if /i not "%CONFIRM%"=="Y" (
    echo  Cancelled.
    goto :END
)

rmdir /s /q "%TARGET%"

if %ERRORLEVEL% equ 0 (
    echo.
    echo  [OK] Uninstalled successfully.
    echo       Restart AutoCAD for changes to take effect.
) else (
    echo.
    echo  [ERROR] Could not remove. Close AutoCAD first and try again.
)

:END
echo.
pause
