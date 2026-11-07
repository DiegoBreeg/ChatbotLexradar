@echo off
setlocal
cd /d "%~dp0"
if not exist "%~dp0Update-LexRadarProduction.ps1" (
  echo Extraia todos os arquivos do ZIP antes de abrir o atualizador.
  echo O arquivo Update-LexRadarProduction.ps1 precisa estar nesta pasta.
  pause
  exit /b 1
)
start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0Update-LexRadarProduction.ps1"
if errorlevel 1 (
  echo Nao foi possivel concluir a atualizacao. Consulte a mensagem exibida na janela.
  pause
  exit /b 1
)
exit /b 0
