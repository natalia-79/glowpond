@echo off
setlocal
set ROOT_DIR=%~dp0..
if "%PORT%"=="" set PORT=8080
if "%API_PORT%"=="" set API_PORT=8090
set CMD=%~1
if "%CMD%"=="" set CMD=serve

if /I "%CMD%"=="serve" goto serve
if /I "%CMD%"=="api" goto api
if /I "%CMD%"=="test-api" goto test_api
if /I "%CMD%"=="docker" goto docker
if /I "%CMD%"=="validate-sql" goto validate_sql
echo Usage: scripts\dev.bat [serve^|api^|test-api^|docker^|validate-sql]
exit /b 1

:serve
echo Serving GlowPond at http://localhost:%PORT%
python -m http.server %PORT% --directory "%ROOT_DIR%\web"
exit /b %ERRORLEVEL%

:api
echo Starting GlowPond Sanctuary API at http://localhost:%API_PORT%
set GLOWPOND_PORT=%API_PORT%
if "%GLOWPOND_DB_PATH%"=="" set GLOWPOND_DB_PATH=%TEMP%\glowpond.db
set PYTHONPATH=%ROOT_DIR%\services\sanctuary-api
python -m sanctuary_api
exit /b %ERRORLEVEL%

:test_api
echo Running Sanctuary Sync API tests...
set PYTHONPATH=%ROOT_DIR%\services\sanctuary-api
python -m unittest discover -s "%ROOT_DIR%\services\sanctuary-api\tests" -v
exit /b %ERRORLEVEL%

:docker
echo Starting GlowPond with Docker Compose...
docker compose -f "%ROOT_DIR%\docker-compose.yml" up --build
exit /b %ERRORLEVEL%

:validate_sql
echo Validating SQL schema, migrations, and seed data...
python -c "import pathlib, sqlite3; root=pathlib.Path(r'%ROOT_DIR%'); c=sqlite3.connect(':memory:'); c.executescript((root/'db'/'schema.sql').read_text(encoding='utf-8')); [c.executescript(m.read_text(encoding='utf-8')) for m in sorted((root/'db'/'migrations').glob('*.sql'))]; c.executescript((root/'db'/'seed.sql').read_text(encoding='utf-8')); rows=c.execute('SELECT * FROM v_lotus_progress').fetchall(); summary=c.execute('SELECT * FROM v_weekly_sanctuary_summary').fetchall(); assert len(rows)>=3 and len(summary)>=2; print('SQL OK:', len(rows), 'progress rows,', len(summary), 'summary rows')"
exit /b %ERRORLEVEL%
