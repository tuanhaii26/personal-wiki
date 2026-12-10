@ECHO OFF
SETLOCAL EnableExtensions
PUSHD "%~dp0"

SET "SERVICE_NAME=GoodbyeDPI_SteamOnly"
SET "DNS_HELPER=%CD%\windows_dns.ps1"

PowerShell.exe -NoProfile -Command ^
  "$p=[Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent(); if($p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){exit 0}else{exit 1}" >NUL 2>&1
IF ERRORLEVEL 1 (
    SET "GDPI_REMOVER=%~f0"
    PowerShell.exe -NoProfile -Command ^
      "Start-Process -FilePath $env:GDPI_REMOVER -ArgumentList '--elevated' -Verb RunAs"
    POPD
    EXIT /B
)

SC.exe query "%SERVICE_NAME%" >NUL 2>&1
IF ERRORLEVEL 1 (
    ECHO The "%SERVICE_NAME%" service is not installed.
) ELSE (
    SC.exe stop "%SERVICE_NAME%" >NUL 2>&1
    TIMEOUT.exe /T 2 /NOBREAK >NUL
    SC.exe delete "%SERVICE_NAME%" >NUL
    IF ERRORLEVEL 1 (
        ECHO ERROR: Windows could not remove the service.
    ) ELSE (
        ECHO The Steam-only GoodbyeDPI service was stopped and removed.
    )
)

IF EXIST "%DNS_HELPER%" (
    PowerShell.exe -NoProfile -ExecutionPolicy Bypass -File "%DNS_HELPER%" -Action Remove
    IF ERRORLEVEL 1 (
        ECHO WARNING: Windows DNS settings could not be restored. Keep windows-dns-backup.json and retry.
    )
) ELSE (
    ECHO WARNING: "%DNS_HELPER%" is missing; Windows DNS settings were not restored.
)

REM Do not delete WinDivert services: another application may be using them.
ECHO Press any key to close.
PAUSE >NUL
POPD
