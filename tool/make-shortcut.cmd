@echo off
rem Make the ISE 453 shortcut on the desktop and in the Start menu (Windows). Double-click this.
rem It runs make-shortcut.js with Windows Script Host directly, so it works whatever app (if any)
rem opens .js files on this machine; the shortcut it makes names wscript.exe the same way.
cscript //nologo "%~dp0make-shortcut.js"
if errorlevel 1 (
  echo Could not make the shortcut.
  pause
) else (
  echo The ISE 453 shortcut is on the desktop and in the Start menu.
  timeout /t 3 >nul
)
