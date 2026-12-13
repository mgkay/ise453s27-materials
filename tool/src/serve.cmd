@echo off
rem Started by start.js with no window (iteration 8b): the tool's messages go to run\tool.log,
rem and a failed start leaves run\tool.failed for start.js to report. Not meant to be opened by hand.
set "HERE=%~dp0.."
rem Started from the tool's folder, as start.cmd and start-mac.sh do: juliaup takes a folder's
rem version (juliaup override set, in the course folder or above) from where julia starts, and a
rem shortcut may start this anywhere.
cd /d "%HERE%"
julia --startup-file=no --project="%HERE%" "%HERE%\src\main.jl" "%~1" > "%HERE%\run\tool.log" 2>&1
if errorlevel 1 echo %errorlevel%> "%HERE%\run\tool.failed"
