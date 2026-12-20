@echo off
setlocal
set ROOT_DIR=%~dp0..
if "%PORT%"=="" set PORT=8080
set CMD=%~1
if "%CMD%"=="" set CMD=serve

if /I "%CMD%"=="serve" goto serve
if /I "%CMD%"=="docker" goto docker
if /I "%CMD%"=="validate-sql" goto validate_sql
echo Usage: scripts\dev.bat [serve^|docker^|validate-sql]
exit /b 1

:serve
echo Serving GlowPond at http://localhost:%PORT%
python -m http.server %PORT% --directory "%ROOT_DIR%\web"
exit /b %ERRORLEVEL%

:docker
echo Starting GlowPond with Docker Compose...
docker compose -f "%ROOT_DIR%\docker-compose.yml" up --build
exit /b %ERRORLEVEL%

:validate_sql
echo Validating SQL schema and seed data...
python -c "import pathlib, sqlite3; root=pathlib.Path(r'%ROOT_DIR%'); c=sqlite3.connect(':memory:'); c.executescript((root/'db'/'schema.sql').read_text(encoding='utf-8')); c.executescript((root/'db'/'seed.sql').read_text(encoding='utf-8')); rows=c.execute('SELECT * FROM v_lotus_progress').fetchall(); assert len(rows)>=3; print('SQL OK:', len(rows), 'rows')"
exit /b %ERRORLEVEL%
