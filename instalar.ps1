# Instala los programas de este repositorio. Uso, en PowerShell:
#   irm https://raw.githubusercontent.com/ircayala/herramientas/main/instalar.ps1 | iex
# (Este archivo va sin tildes a proposito, para que funcione en cualquier PowerShell.)
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $tmp = Join-Path $env:TEMP ('herramientas-' + [guid]::NewGuid().ToString('N'))
    try {
        Write-Host 'Descargando...'
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        New-Item -ItemType Directory -Path $tmp | Out-Null
        Invoke-WebRequest -Uri 'https://codeload.github.com/ircayala/herramientas/zip/refs/heads/main' -OutFile (Join-Path $tmp 'h.zip') -UseBasicParsing
        Expand-Archive -LiteralPath (Join-Path $tmp 'h.zip') -DestinationPath $tmp

        # Cada carpeta con un Instalar.ps1 es un programa
        $programas = @(Get-ChildItem -LiteralPath (Join-Path $tmp 'herramientas-main') -Directory |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'Instalar.ps1') } | Sort-Object Name)
        if ($programas.Count -eq 0) { throw 'No hay ningun programa para instalar.' }
        $elegido = $programas[0]
        if ($programas.Count -gt 1) {
            Write-Host 'Que programa quieres instalar?'
            for ($i = 0; $i -lt $programas.Count; $i++) { Write-Host "  $($i + 1) = $($programas[$i].Name)" }
            do { $n = 0; $ok = [int]::TryParse((Read-Host 'Escribe el numero y pulsa Enter'), [ref]$n) } until ($ok -and $n -ge 1 -and $n -le $programas.Count)
            $elegido = $programas[$n - 1]
        }
        & powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $elegido.FullName 'Instalar.ps1')
    } catch {
        Write-Host "NO SE HA PODIDO INSTALAR: $($_.Exception.Message)" -ForegroundColor Red
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
