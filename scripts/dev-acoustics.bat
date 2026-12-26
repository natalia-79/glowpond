@echo off
setlocal
set ROOT_DIR=%~dp0..
set ACOUSTICS_DIR=%ROOT_DIR%\services\pond-acoustics
if "%ACOUSTICS_PORT%"=="" set ACOUSTICS_PORT=8092
set CMD=%~1
if "%CMD%"=="" set CMD=help

if /I "%CMD%"=="test" goto test
if /I "%CMD%"=="serve" goto serve
if /I "%CMD%"=="render" goto render
if /I "%CMD%"=="presets" goto presets
if /I "%CMD%"=="check" goto check
echo Usage: scripts\dev-acoustics.bat [test^|serve^|render^|presets^|check]
exit /b 1

:test
pushd "%ACOUSTICS_DIR%"
cargo test -- --nocapture
set EXITCODE=%ERRORLEVEL%
popd
exit /b %EXITCODE%

:serve
echo Starting GlowPond Pond Acoustics at http://localhost:%ACOUSTICS_PORT%
pushd "%ACOUSTICS_DIR%"
cargo run --quiet -- --serve --port %ACOUSTICS_PORT%
set EXITCODE=%ERRORLEVEL%
popd
exit /b %EXITCODE%

:render
pushd "%ACOUSTICS_DIR%"
cargo run --quiet -- --render-wav morning-mist %TEMP%\glowpond-morning-mist-preview.wav --seconds 1
set EXITCODE=%ERRORLEVEL%
popd
exit /b %EXITCODE%

:presets
pushd "%ACOUSTICS_DIR%"
cargo run --quiet -- --presets
set EXITCODE=%ERRORLEVEL%
popd
exit /b %EXITCODE%

:check
call :test
if errorlevel 1 exit /b %ERRORLEVEL%
call :render
exit /b %ERRORLEVEL%
