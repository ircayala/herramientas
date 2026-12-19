# Instalador del Gestor de descargas. Se ejecuta con doble clic en "Instalar.cmd".
# Los parámetros solo sirven para hacer pruebas; normalmente no hace falta ninguno.
param(
    [string]$Carpeta = (Join-Path $env:USERPROFILE 'Herramientas\GestorDescargas'),
    [string]$Descargas,
    [string]$Documentos = [Environment]::GetFolderPath('MyDocuments'),
    [ValidateSet('', 'preguntar', 'conservar')][string]$Existentes = '',
    [switch]$SoloCopiar   # no arranca el gestor ni lo añade al Inicio de Windows
)
$ErrorActionPreference = 'Stop'

try {
    Write-Host ''
    Write-Host '=== Instalador del Gestor de descargas ===' -ForegroundColor Cyan
    Write-Host ''

    $origen = Join-Path $PSScriptRoot 'programa'
    $archivos = 'GestorDescargas.ps1', 'Iniciar gestor.vbs', 'Actualizar.ps1', 'version.txt', 'LEEME.txt'
    foreach ($a in $archivos) {
        if (-not (Test-Path -LiteralPath (Join-Path $origen $a))) { throw "Falta el archivo '$a'. Vuelve a descargar el programa." }
    }

    if (-not $Descargas) { $Descargas = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path }
    if (-not (Test-Path -LiteralPath $Descargas)) { throw "No encuentro la carpeta Descargas ($Descargas)." }
    Write-Host "Carpeta que se va a vigilar: $Descargas"
    Write-Host ''

    # 1) Qué hacer con lo que ya hay en Descargas (solo la primera vez)
    $estado = Join-Path $Carpeta 'estado.json'
    $yaHay = @(Get-ChildItem -LiteralPath $Descargas)
    if (-not (Test-Path -LiteralPath $estado) -and $yaHay.Count -gt 0) {
        if (-not $Existentes) {
            Write-Host ''
            Write-Host "En Descargas ya hay $($yaHay.Count) archivos o carpetas. ¿Qué hago con ellos?"
            Write-Host '  1 = Dejarlos como están y preguntar solo por las descargas nuevas'
            Write-Host '  2 = Preguntarme por todos, uno a uno'
            do { $r = (Read-Host 'Escribe 1 o 2 y pulsa Enter').Trim() } until ($r -in '1', '2')
            $Existentes = if ($r -eq '1') { 'conservar' } else { 'preguntar' }
        }
    }

    # 2) Si ya estaba instalado y en marcha, cerrarlo para poder actualizarlo
    if (-not $SoloCopiar) {
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
            Where-Object { $_.CommandLine -like '*\GestorDescargas.ps1*' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
    }

    # 3) Copiar el programa y guardar la configuración
    New-Item -ItemType Directory -Path $Carpeta -Force | Out-Null
    foreach ($c in 'Personal', 'Trabajo') { New-Item -ItemType Directory -Path (Join-Path $Documentos $c) -Force | Out-Null }
    foreach ($a in $archivos) { Copy-Item -LiteralPath (Join-Path $origen $a) -Destination $Carpeta -Force }
    [pscustomobject]@{ Descargas = $Descargas; Documentos = $Documentos } | ConvertTo-Json |
        Set-Content -LiteralPath (Join-Path $Carpeta 'config.json') -Encoding UTF8
    if ($Existentes -eq 'conservar') {
        $lista = @($yaHay | ForEach-Object { [pscustomobject]@{ Nombre = $_.Name; Decision = 'siempre'; Caduca = $null } })
        ConvertTo-Json -InputObject $lista | Set-Content -LiteralPath $estado -Encoding UTF8
    }

    # 4) Arranque automático con Windows, y arrancarlo ahora
    if (-not $SoloCopiar) {
        $vbs = Join-Path $Carpeta 'Iniciar gestor.vbs'
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Startup')) 'Gestor de descargas.lnk'))
        $lnk.TargetPath = "$env:WINDIR\System32\wscript.exe"
        $lnk.Arguments = "`"$vbs`""
        $lnk.WorkingDirectory = $Carpeta
        $lnk.Description = 'Pregunta qué hacer con cada descarga'
        $lnk.Save()
        Start-Process "$env:WINDIR\System32\wscript.exe" -ArgumentList "`"$vbs`""
        Write-Host ''
        Write-Host 'Comprobando que arranca...'
        $ok = $false
        foreach ($i in 1..15) {
            Start-Sleep -Seconds 1
            if (Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*\GestorDescargas.ps1*' }) { $ok = $true; if ($i -ge 4) { break } } else { $ok = $false }
        }
        if (-not $ok) { throw 'El programa se ha copiado, pero no ha arrancado.' }
    }

    Write-Host ''
    Write-Host 'INSTALADO CORRECTAMENTE' -ForegroundColor Green
    Write-Host "  Programa:            $Carpeta"
    Write-Host "  Guarda documentos en: $Documentos (Personal o Trabajo, eliges cada vez)"
    Write-Host ''
    Write-Host 'Descarga cualquier archivo para probarlo: saldrá una ventana en unos 10 segundos.'
    exit 0
} catch {
    Write-Host ''
    Write-Host "NO SE HA PODIDO INSTALAR: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Haz una foto o copia este mensaje y enséñaselo a Claude.'
    exit 1
}
