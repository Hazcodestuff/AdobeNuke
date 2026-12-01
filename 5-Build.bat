@echo off
cd /d "%~dp0"

set "CSC=C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"

if not exist "%CSC%" (
    echo ERROR: C# compiler not found. Install .NET Framework 4.x.
    pause
    exit /b 1
)

"%CSC%" /nologo /target:exe /optimize+ /out:AdobeNuke.exe /resource:AdobeNuke.ps1,AdobeNuke.ps1 Program.cs

if errorlevel 1 (
    echo.
    echo BUILD FAILED.
) else (
    echo.
    echo BUILD OK: AdobeNuke.exe
)
pause
