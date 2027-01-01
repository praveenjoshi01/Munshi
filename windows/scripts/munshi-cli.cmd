@echo off
rem Munshi on the command line: munshi-cli --models, --download <id> --accept, --use <id>, --fix "<text>", --polish "<text>"
setlocal
set ELECTRON_RUN_AS_NODE=1
"%~dp0Munshi.exe" "%~dp0resources\app.asar\out\main\cli.js" %*
exit /b %ERRORLEVEL%
