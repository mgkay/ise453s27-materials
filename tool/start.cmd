@echo off
rem Start the ISE 453 course dashboard IN A CONSOLE WINDOW, for troubleshooting: the window shows
rem everything the tool says. The usual start is start.js, which runs it with no window at all
rem (iteration 8b). The page opens in the browser; closing the tab stops it.
rem What opens: the student's work folder, ISE453\work, found from this file's own place (the tool
rem is ISE453\materials\tool, so it is ..\..\work). An argument names a script or folder instead. A
rem development checkout has no ..\..\work: there the variable PROTO_FIRST names the script
rem (dev-start.cmd sets it), and failing that dev-first.txt beside this file does.
cd /d "%~dp0"
set "first=%~1"
if not defined first for %%I in ("%~dp0..\..\work") do if exist "%%~fI\" set "first=%%~fI"
if not defined first set "first=%PROTO_FIRST%"
rem A development checkout's last resort: dev-first.txt beside this file names a script relative to
rem this folder. It is never in the payload, so a student's tool never reads it.
if not defined first if exist "%~dp0dev-first.txt" for /f "usebackq eol=# delims=" %%L in ("%~dp0dev-first.txt") do if not defined first if exist "%~dp0%%L" set "first=%~dp0%%L"
if not defined first (
  echo There is no work folder to open: this tool is not in an ISE453 folder ^(ISE453\materials\tool^).
  pause
  exit /b 1
)
julia --startup-file=no --project="%~dp0." "%~dp0src\main.jl" "%first%"
if errorlevel 1 pause
