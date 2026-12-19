# Descarga de GitHub la última versión del Gestor de descargas y la instala.
# Conserva estado.json (plazos y decisiones) y registro.txt.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$url = 'https://codeload.github.com/ircayala/herramientas/zip/refs/heads/main'
$tmp = Join-Path $env:TEMP ('herramientas-' + [guid]::NewGuid().ToString('N'))
$codigo = 1
try {
    Write-Host 'Descargando la última versión...'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    New-Item -ItemType Directory -Path $tmp | Out-Null
    Invoke-WebRequest -Uri $url -OutFile (Join-Path $tmp 'h.zip') -UseBasicParsing
    Expand-Archive -LiteralPath (Join-Path $tmp 'h.zip') -DestinationPath $tmp
    $instalador = Join-Path $tmp 'herramientas-main\gestor-descargas\Instalar.ps1'
    & powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $instalador
    $codigo = $LASTEXITCODE
} catch {
    Write-Host "NO SE HA PODIDO ACTUALIZAR: $($_.Exception.Message)" -ForegroundColor Red
} finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($codigo -ne 0) { Write-Host 'Sigues teniendo tus plazos guardados.'; [void](Read-Host 'Pulsa Enter para cerrar') } else { Start-Sleep -Seconds 4 }
exit $codigo
