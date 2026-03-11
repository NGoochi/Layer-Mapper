@echo off
setlocal

echo.
echo  ============================================
echo   Event Layer Mapper - Build Script
echo  ============================================
echo.

set "ROOT=%~dp0"
set "SRC=%ROOT%src"
set "BUNDLE=%ROOT%deploy\EventLayerMapper.bundle\Contents"

:: Step 1: Build the .NET project
echo  [1/3] Building .NET project...
dotnet build "%SRC%\EventLayerMapper.csproj" -c Release --nologo -v q

if %ERRORLEVEL% neq 0 (
    echo.
    echo  [ERROR] Build failed. Check errors above.
    goto :END
)
echo        OK

:: Step 2: Clean and create bundle Contents directory
echo  [2/3] Assembling bundle...

if exist "%BUNDLE%" rmdir /s /q "%BUNDLE%"
mkdir "%BUNDLE%"
mkdir "%BUNDLE%\ui"
mkdir "%BUNDLE%\config"

:: Copy DLL and dependencies from bin/
copy /y "%ROOT%bin\EventLayerMapper.dll" "%BUNDLE%\" >nul
copy /y "%ROOT%bin\EventLayerMapper.deps.json" "%BUNDLE%\" >nul 2>nul

:: Copy managed WebView2 DLLs
for %%f in ("%ROOT%bin\Microsoft.Web.WebView2*.dll") do (
    copy /y "%%f" "%BUNDLE%\" >nul
)

:: Copy native WebView2Loader.dll directly alongside the plugin DLL
:: (AutoCAD's plugin host doesn't resolve runtimes/RID/native/ paths)
if exist "%ROOT%bin\runtimes\win-x64\native\WebView2Loader.dll" (
    copy /y "%ROOT%bin\runtimes\win-x64\native\WebView2Loader.dll" "%BUNDLE%\" >nul
)

:: Copy LISP bridge
copy /y "%ROOT%bridge.lsp" "%BUNDLE%\" >nul

:: Copy UI files
copy /y "%ROOT%ui\palette.html" "%BUNDLE%\ui\" >nul
copy /y "%ROOT%ui\palette.js" "%BUNDLE%\ui\" >nul
copy /y "%ROOT%ui\palette.css" "%BUNDLE%\ui\" >nul

:: Copy config files
copy /y "%ROOT%config\default_rules.json" "%BUNDLE%\config\" >nul
copy /y "%ROOT%config\layer_schema.json" "%BUNDLE%\config\" >nul
copy /y "%ROOT%config\default_explode_patterns.json" "%BUNDLE%\config\" >nul 2>nul

echo        OK

:: Step 3: Summary
echo  [3/3] Bundle ready!
echo.
echo  ============================================
echo   Deploy folder:
echo     %ROOT%deploy\
echo.
echo   Contents:
echo     deploy\
echo       Install.bat          (give to user)
echo       Uninstall.bat        (give to user)
echo       EventLayerMapper.bundle\
echo         PackageContents.xml
echo         Contents\
echo           EventLayerMapper.dll
echo           bridge.lsp
echo           ui\  (HTML/JS/CSS)
echo           config\  (rules + schema)
echo.
echo   To distribute:
echo     Zip the deploy\ folder and send it.
echo     User runs Install.bat, restarts AutoCAD,
echo     types ELM.
echo  ============================================

:END
echo.
pause
