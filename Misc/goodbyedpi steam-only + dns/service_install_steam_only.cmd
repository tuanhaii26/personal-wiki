@ECHO OFF
SETLOCAL EnableExtensions
PUSHD "%~dp0"

SET "SERVICE_NAME=GoodbyeDPI_SteamOnly"
SET "_arch=x86"
IF /I "%PROCESSOR_ARCHITECTURE%"=="AMD64" SET "_arch=x86_64"
IF /I "%PROCESSOR_ARCHITECTURE%"=="ARM64" SET "_arch=x86_64"
IF DEFINED PROCESSOR_ARCHITEW6432 SET "_arch=x86_64"

SET "GDPI_EXE=%CD%\%_arch%\goodbyedpi.exe"
SET "STEAM_DOMAINS=%CD%\steam-domains.txt"
SET "DNS_HELPER=%CD%\windows_dns.ps1"
SET "DNS_AVAILABLE=1"
SET "DNS_CONFIGURED=0"

REM GoodbyeDPI needs administrator rights to load WinDivert and run as a service.
PowerShell.exe -NoProfile -Command ^
  "$p=[Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent(); if($p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){exit 0}else{exit 1}" >NUL 2>&1
IF ERRORLEVEL 1 (
    SET "GDPI_INSTALLER=%~f0"
    PowerShell.exe -NoProfile -Command ^
      "Start-Process -FilePath $env:GDPI_INSTALLER -ArgumentList '--elevated' -Verb RunAs"
    POPD
    EXIT /B
)

IF NOT EXIST "%GDPI_EXE%" (
    ECHO ERROR: GoodbyeDPI was not found at:
    ECHO   "%GDPI_EXE%"
    GOTO :FAILED
)

IF NOT EXIST "%STEAM_DOMAINS%" (
    ECHO ERROR: The Steam domain list was not found at:
    ECHO   "%STEAM_DOMAINS%"
    GOTO :FAILED
)

IF NOT EXIST "%DNS_HELPER%" (
    ECHO WARNING: The Windows DNS helper was not found at:
    ECHO   "%DNS_HELPER%"
    ECHO The Steam-only service will still be installed without DNS setup.
    SET "DNS_AVAILABLE=0"
)

REM Stop our own older instance before checking for conflicting GoodbyeDPI copies.
SC.exe query "%SERVICE_NAME%" >NUL 2>&1
IF NOT ERRORLEVEL 1 (
    SC.exe stop "%SERVICE_NAME%" >NUL 2>&1
    TIMEOUT.exe /T 2 /NOBREAK >NUL
)

REM Do not silently replace the service installed by the bundled stock scripts.
SC.exe query "GoodbyeDPI" >NUL 2>&1
IF NOT ERRORLEVEL 1 (
    ECHO ERROR: The existing "GoodbyeDPI" service is still installed.
    ECHO Remove it with service_remove.cmd before installing the Steam-only service.
    GOTO :FAILED
)

REM Two GoodbyeDPI instances would both intercept the same traffic.
TASKLIST.exe /FI "IMAGENAME eq goodbyedpi.exe" 2>NUL | FINDSTR.exe /I /C:"goodbyedpi.exe" >NUL
IF NOT ERRORLEVEL 1 (
    ECHO ERROR: Another goodbyedpi.exe instance is already running.
    ECHO Close its console or remove/stop the existing GoodbyeDPI service, then run this script again.
    GOTO :FAILED
)

REM Configure Windows-wide Google DNS on Ethernet/Wi-Fi adapters.
REM Windows 10 uses standard DNS; Windows 11 uses DNS over HTTPS.
REM Saves existing IPv4/IPv6 settings so the removal script can restore them.
REM DNS is optional: its failure must not prevent the service from installing.
IF "%DNS_AVAILABLE%"=="0" GOTO :INSTALL_SERVICE

PowerShell.exe -NoProfile -ExecutionPolicy Bypass -File "%DNS_HELPER%" -Action Install
IF ERRORLEVEL 1 (
    ECHO WARNING: Google DNS/DoH setup did not complete.
    ECHO Continuing with Steam-only service installation.
    ECHO Keep windows-dns-backup.json if present; DNS can be checked separately.
) ELSE (
    SET "DNS_CONFIGURED=1"
)

:INSTALL_SERVICE
REM -8 keeps the modern TCP circumvention methods but, unlike -9, does not
REM block QUIC globally. --blacklist limits packet modification to these hosts.
SC.exe query "%SERVICE_NAME%" >NUL 2>&1
IF ERRORLEVEL 1 (
    SC.exe create "%SERVICE_NAME%" binPath= "\"%GDPI_EXE%\" -8 --blacklist \"%STEAM_DOMAINS%\"" start= auto DisplayName= "GoodbyeDPI - Steam domains only" >NUL
) ELSE (
    SC.exe config "%SERVICE_NAME%" binPath= "\"%GDPI_EXE%\" -8 --blacklist \"%STEAM_DOMAINS%\"" start= auto DisplayName= "GoodbyeDPI - Steam domains only" >NUL
)
IF ERRORLEVEL 1 (
    ECHO ERROR: Windows could not create or update the service.
    GOTO :FAILED
)

SC.exe description "%SERVICE_NAME%" "GoodbyeDPI restricted to Steam HTTP/TLS host names" >NUL
SC.exe start "%SERVICE_NAME%" >NUL
IF ERRORLEVEL 1 (
    ECHO ERROR: The service was installed but could not be started.
    ECHO Run:  sc query "%SERVICE_NAME%"
    GOTO :FAILED
)

ECHO GoodbyeDPI is now running silently as "%SERVICE_NAME%".
ECHO Only host names in steam-domains.txt are eligible for circumvention.
IF "%DNS_CONFIGURED%"=="1" (
    ECHO Windows uses Google DNS on its configured Ethernet/Wi-Fi interfaces.
) ELSE (
    ECHO WARNING: The service is running, but Google DNS/DoH setup did not complete.
    ECHO Check Windows DNS settings separately; keep any existing DNS backup.
)
ECHO It will start automatically with Windows.
ECHO.
ECHO Press any key to close this installer.
PAUSE >NUL
POPD
EXIT /B 0

:FAILED
IF "%DNS_CONFIGURED%"=="1" (
    PowerShell.exe -NoProfile -ExecutionPolicy Bypass -File "%DNS_HELPER%" -Action Remove
    IF ERRORLEVEL 1 ECHO ERROR: DNS restoration failed. Keep windows-dns-backup.json and retry the removal script.
)
ECHO.
ECHO No unrelated GoodbyeDPI process or service was changed.
ECHO Press any key to close.
PAUSE >NUL
POPD
EXIT /B 1
