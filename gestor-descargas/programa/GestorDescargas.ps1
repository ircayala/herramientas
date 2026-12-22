# ============================================================
#  Gestor de descargas
#  Vigila la carpeta Descargas. Cuando termina una descarga,
#  pregunta qué hacer con el archivo:
#    - Borrarlo (a la papelera)
#    - Conservarlo un tiempo (luego va solo a la papelera)
#    - Guardarlo en Documentos (Personal o Trabajo)
#    - Conservarlo siempre
#  Nunca borra para siempre sin preguntar: todo va a la papelera.
# ============================================================

Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic
[System.Windows.Forms.Application]::EnableVisualStyles()

$Base       = $PSScriptRoot
$Config     = Get-Content -LiteralPath (Join-Path $Base 'config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$Descargas  = $Config.Descargas
$Documentos = $Config.Documentos
$EstadoPath = Join-Path $Base 'estado.json'
$LogPath    = Join-Path $Base 'registro.txt'

# Solo una copia del programa a la vez
$creado = $false
$script:Mutex = New-Object System.Threading.Mutex($true, 'Local\GestorDescargas', [ref]$creado)
if (-not $creado) { exit }

# Archivos que no se preguntan (descargas a medias, temporales, ocultos)
$ExtIgnoradas = '.crdownload', '.part', '.partial', '.tmp', '.download', '.opdownload', '.!ut'
# Cada plazo calcula la fecha de borrado a partir de ahora
$Plazos = [ordered]@{
    '1 hora'   = { (Get-Date).AddHours(1) }
    '24 horas' = { (Get-Date).AddHours(24) }
    '1 semana' = { (Get-Date).AddDays(7) }
    '1 mes'    = { (Get-Date).AddMonths(1) }
    '3 meses'  = { (Get-Date).AddMonths(3) }
    '6 meses'  = { (Get-Date).AddMonths(6) }
    '1 año'    = { (Get-Date).AddYears(1) }
}

$script:Vistos     = @{}   # nombre -> firma (tamaño|fecha) de la última revisión
$script:Pospuestos = @{}   # nombre -> no volver a preguntar antes de esta hora
$script:Ocupado    = $false

# ---------- utilidades ----------
function Anotar([string]$texto) {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm')  $texto" | Add-Content -LiteralPath $LogPath -Encoding UTF8
}

function Leer-Estado {
    $h = @{}
    if (Test-Path -LiteralPath $EstadoPath) {
        try {
            $datos = Get-Content -LiteralPath $EstadoPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($e in @($datos)) { if ($e -and $e.Nombre) { $h[$e.Nombre] = $e } }
        } catch { Anotar "AVISO: no se pudo leer estado.json ($($_.Exception.Message))" }
    }
    $h
}

function Guardar-Estado {
    $lista = @($script:Estado.Values | ForEach-Object {
        [pscustomobject]@{ Nombre = $_.Nombre; Decision = $_.Decision; Caduca = $_.Caduca }
    })
    ConvertTo-Json -InputObject $lista -Depth 3 | Set-Content -LiteralPath $EstadoPath -Encoding UTF8
}

function Tamano($item) {
    if ($item.PSIsContainer) {
        $s = (Get-ChildItem -LiteralPath $item.FullName -Recurse -File -Force -ErrorAction SilentlyContinue |
              Measure-Object Length -Sum).Sum
        if ($s) { [int64]$s } else { [int64]0 }
    } else { [int64]$item.Length }
}

function Texto-Tamano([int64]$b) {
    if ($b -ge 1GB) { '{0:N1} GB' -f ($b / 1GB) }
    elseif ($b -ge 1MB) { '{0:N1} MB' -f ($b / 1MB) }
    else { '{0:N0} KB' -f [math]::Ceiling($b / 1KB) }
}

function Ignorar($item) {
    if ($item.Attributes -band [IO.FileAttributes]::Hidden) { return $true }
    if ($item.Attributes -band [IO.FileAttributes]::System) { return $true }
    if ($item.Name -like '~$*' -or $item.Name -eq 'desktop.ini') { return $true }
    if (-not $item.PSIsContainer -and $ExtIgnoradas -contains $item.Extension.ToLower()) { return $true }
    # Firefox crea el archivo vacío y descarga en "nombre.part": esperar a que termine
    if (Test-Path -LiteralPath ($item.FullName + '.part')) { return $true }
    return $false
}

function Esta-Libre($item) {
    if ($item.PSIsContainer) { return $true }
    try { $fs = [IO.File]::Open($item.FullName, 'Open', 'Read', 'None'); $fs.Close(); $true } catch { $false }
}

function Nombre-Libre([string]$carpeta, [string]$nombre) {
    $destino = Join-Path $carpeta $nombre
    if (-not (Test-Path -LiteralPath $destino)) { return $destino }
    $base = [IO.Path]::GetFileNameWithoutExtension($nombre); $ext = [IO.Path]::GetExtension($nombre)
    $n = 2
    do { $destino = Join-Path $carpeta "$base ($n)$ext"; $n++ } while (Test-Path -LiteralPath $destino)
    $destino
}

function Avisar([string]$texto) {
    $script:Icono.ShowBalloonTip(5000, 'Gestor de descargas', $texto, 'Info')
}

# Devuelve 'ok', 'rechazado' (el usuario dijo que no) o 'error'
function Enviar-Papelera([string]$ruta, [string]$motivo) {
    try {
        $item = Get-Item -LiteralPath $ruta -Force
        $tam = Tamano $item
        if ($tam -gt 4GB) {
            $r = [System.Windows.Forms.MessageBox]::Show(
                "«$($item.Name)» ocupa $(Texto-Tamano $tam) y no cabe en la papelera de reciclaje.`n`n" +
                "Si lo borro, se borrará PARA SIEMPRE y no se podrá recuperar.`n`n¿Lo borro?",
                'Gestor de descargas', 'YesNo', 'Warning', 'Button2')
            if ($r -ne 'Yes') { return 'rechazado' }
        }
        if ($item.PSIsContainer) {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($ruta, 'OnlyErrorDialogs', 'SendToRecycleBin')
        } else {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($ruta, 'OnlyErrorDialogs', 'SendToRecycleBin')
        }
        Anotar "Papelera: $($item.Name) ($motivo)"
        return 'ok'
    } catch {
        Anotar "ERROR al borrar $ruta : $($_.Exception.Message)"
        return 'error'
    }
}

# ---------- ventana de pregunta ----------
function Mostrar-Ventana($item) {
    $fuente  = New-Object System.Drawing.Font('Segoe UI', 10)
    $negrita = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)

    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'Nueva descarga'
    $f.ClientSize = New-Object System.Drawing.Size(480, 400)
    $f.StartPosition = 'CenterScreen'
    $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.TopMost = $true
    $f.Font = $fuente
    $f.Tag = @('posponer', 30)   # si se cierra con la X

    $l1 = New-Object System.Windows.Forms.Label
    $l1.Text = if ($item.PSIsContainer) { 'Ha aparecido una carpeta nueva en Descargas:' } else { 'Se ha descargado un archivo nuevo:' }
    $l1.SetBounds(20, 15, 440, 22)

    $l2 = New-Object System.Windows.Forms.Label
    $l2.Text = $item.Name; $l2.Font = $negrita; $l2.AutoEllipsis = $true
    $l2.SetBounds(20, 40, 440, 44)

    $l3 = New-Object System.Windows.Forms.Label
    $l3.Text = "Tamaño: $(Texto-Tamano (Tamano $item))"
    $l3.ForeColor = [System.Drawing.Color]::DimGray
    $l3.SetBounds(20, 86, 440, 22)

    $bAbrir = New-Object System.Windows.Forms.Button
    $bAbrir.Text = 'Abrirlo para ver qué es'; $bAbrir.SetBounds(20, 115, 440, 34)
    $bAbrir.Add_Click({ try { Invoke-Item -LiteralPath $item.FullName } catch {} })

    $bBorrar = New-Object System.Windows.Forms.Button
    $bBorrar.Text = 'Borrar (a la papelera de reciclaje)'; $bBorrar.SetBounds(20, 160, 440, 34)
    $bBorrar.ForeColor = [System.Drawing.Color]::DarkRed
    $bBorrar.Add_Click({ $f.Tag = @('borrar'); $f.Close() })

    $l4 = New-Object System.Windows.Forms.Label
    $l4.Text = 'Conservarlo en Descargas:'; $l4.SetBounds(20, 212, 185, 24)
    $combo = New-Object System.Windows.Forms.ComboBox
    $combo.DropDownStyle = 'DropDownList'; $combo.SetBounds(205, 208, 130, 28)
    foreach ($k in $Plazos.Keys) { [void]$combo.Items.Add($k) }
    $combo.SelectedItem = '1 mes'
    $bPlazo = New-Object System.Windows.Forms.Button
    $bPlazo.Text = 'Aceptar'; $bPlazo.SetBounds(345, 205, 115, 34)
    $bPlazo.Add_Click({ $f.Tag = @('plazo', [string]$combo.SelectedItem); $f.Close() })

    # Un botón por carpeta: Personal y Trabajo
    $elegirCarpeta = {
        $inicio = Join-Path $Documentos $this.Tag
        if (-not (Test-Path -LiteralPath $inicio)) { New-Item -ItemType Directory -Path $inicio -Force | Out-Null }
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Elige la carpeta donde guardarlo. Puedes crear una nueva con el botón "Crear nueva carpeta".'
        $dlg.ShowNewFolderButton = $true
        $dlg.SelectedPath = $inicio
        if ($dlg.ShowDialog($f) -eq 'OK') { $f.Tag = @('mover', $dlg.SelectedPath); $f.Close() }
    }
    $bPersonal = New-Object System.Windows.Forms.Button
    $bPersonal.Text = 'Guardar en Personal...'; $bPersonal.Tag = 'Personal'; $bPersonal.SetBounds(20, 250, 215, 34)
    $bPersonal.Add_Click($elegirCarpeta)
    $bTrabajo = New-Object System.Windows.Forms.Button
    $bTrabajo.Text = 'Guardar en Trabajo...'; $bTrabajo.Tag = 'Trabajo'; $bTrabajo.SetBounds(245, 250, 215, 34)
    $bTrabajo.Add_Click($elegirCarpeta)

    $bSiempre = New-Object System.Windows.Forms.Button
    $bSiempre.Text = 'Conservarlo siempre en Descargas'; $bSiempre.SetBounds(20, 295, 440, 34)
    $bSiempre.Add_Click({ $f.Tag = @('siempre'); $f.Close() })

    $posponer = { $f.Tag = @('posponer', $this.Tag); $f.Close() }
    $bLuego10 = New-Object System.Windows.Forms.Button
    $bLuego10.Text = 'Recordar en 10 minutos'; $bLuego10.Tag = 10; $bLuego10.SetBounds(20, 350, 215, 34)
    $bLuego10.ForeColor = [System.Drawing.Color]::DimGray
    $bLuego10.Add_Click($posponer)
    $bLuego30 = New-Object System.Windows.Forms.Button
    $bLuego30.Text = 'Recordar en media hora'; $bLuego30.Tag = 30; $bLuego30.SetBounds(245, 350, 215, 34)
    $bLuego30.ForeColor = [System.Drawing.Color]::DimGray
    $bLuego30.Add_Click($posponer)

    $f.Controls.AddRange(@($l1, $l2, $l3, $bAbrir, $bBorrar, $l4, $combo, $bPlazo, $bPersonal, $bTrabajo, $bSiempre, $bLuego10, $bLuego30))
    $f.Add_Shown({ $f.Activate() })
    [void]$f.ShowDialog()
    $res = $f.Tag
    $f.Dispose()
    return ,$res
}

function Preguntar($item) {
    $nombre = $item.Name
    $res = Mostrar-Ventana $item
    $accion = $res[0]

    # Puede que mientras la ventana estaba abierta el archivo haya desaparecido
    if ($accion -ne 'posponer' -and -not (Test-Path -LiteralPath $item.FullName)) { return }

    switch ($accion) {
        'borrar' {
            $r = Enviar-Papelera $item.FullName 'elegido al descargarlo'
            if ($r -eq 'rechazado') { $script:Pospuestos[$nombre] = (Get-Date).AddMinutes(30) }
            if ($r -eq 'error') { Fallo $nombre 'borrarlo' }
        }
        'plazo' {
            $fecha = & $Plazos[$res[1]]
            $script:Estado[$nombre] = [pscustomobject]@{ Nombre = $nombre; Decision = 'hasta'; Caduca = $fecha.ToString('s') }
            Guardar-Estado
            Anotar "Conservar hasta $($fecha.ToString('dd/MM/yyyy HH:mm')): $nombre"
        }
        'mover' {
            try {
                $destino = Nombre-Libre $res[1] $nombre
                Move-Item -LiteralPath $item.FullName -Destination $destino -ErrorAction Stop
                Anotar "Movido a $destino"
                Avisar "Guardado en $(Split-Path $destino -Parent)"
            } catch {
                Anotar "ERROR al mover $nombre : $($_.Exception.Message)"
                Fallo $nombre 'moverlo'
            }
        }
        'siempre' {
            $script:Estado[$nombre] = [pscustomobject]@{ Nombre = $nombre; Decision = 'siempre'; Caduca = $null }
            Guardar-Estado
            Anotar "Conservar siempre: $nombre"
        }
        default { $script:Pospuestos[$nombre] = (Get-Date).AddMinutes($res[1]) }
    }
    $script:Vistos.Remove($nombre)
}

function Fallo([string]$nombre, [string]$que) {
    [void][System.Windows.Forms.MessageBox]::Show(
        "No he podido $que «$nombre».`n`nPuede que esté abierto en otro programa. Ciérralo y te volveré a preguntar en un minuto.",
        'Gestor de descargas', 'OK', 'Warning')
    $script:Pospuestos[$nombre] = (Get-Date).AddMinutes(1)
}

# ---------- revisión periódica ----------
function Revisar {
    $ahora = Get-Date

    # 1) Archivos cuyo plazo ha terminado, y limpiar los que ya no existen
    $cambio = $false
    foreach ($e in @($script:Estado.Values)) {
        $ruta = Join-Path $Descargas $e.Nombre
        if (-not (Test-Path -LiteralPath $ruta)) { $script:Estado.Remove($e.Nombre); $cambio = $true; continue }
        if ($e.Decision -eq 'hasta' -and [datetime]$e.Caduca -le $ahora) {
            # Si está abierto en otro programa, esperar a que se cierre
            if (-not (Esta-Libre (Get-Item -LiteralPath $ruta -Force))) { continue }
            $r = Enviar-Papelera $ruta "terminó su plazo"
            if ($r -eq 'ok') {
                $script:Estado.Remove($e.Nombre); $cambio = $true
                Avisar "«$($e.Nombre)» ha terminado su plazo y está en la papelera."
            } elseif ($r -eq 'rechazado') {
                $e.Decision = 'siempre'; $e.Caduca = $null; $cambio = $true
                Anotar "Conservar siempre (no se quiso borrar al caducar): $($e.Nombre)"
            }
        }
    }
    if ($cambio) { Guardar-Estado }

    # 2) Descargas nuevas
    foreach ($item in @(Get-ChildItem -LiteralPath $Descargas -Force -ErrorAction SilentlyContinue)) {
        if (Ignorar $item) { continue }
        $n = $item.Name
        if ($script:Estado.ContainsKey($n)) { continue }
        if ($script:Pospuestos.ContainsKey($n) -and $script:Pospuestos[$n] -gt $ahora) { continue }
        # Esperar a que deje de cambiar (la descarga ha terminado)
        $firma = "$(Tamano $item)|$($item.LastWriteTime.Ticks)"
        if ($script:Vistos[$n] -ne $firma) { $script:Vistos[$n] = $firma; continue }
        if (($ahora - $item.LastWriteTime).TotalSeconds -lt 5) { continue }
        if (-not (Esta-Libre $item)) { continue }
        Preguntar $item
    }
}

# ---------- actualizaciones ----------
# Compara version.txt con la publicada en GitHub. Nunca actualiza sin preguntar.
$UrlVersion = 'https://raw.githubusercontent.com/ircayala/herramientas/main/gestor-descargas/programa/version.txt'
$script:ProximaComprobacion = (Get-Date).AddMinutes(1)

function Version-Instalada {
    try { [version](Get-Content -LiteralPath (Join-Path $Base 'version.txt') -Raw).Trim() } catch { [version]'0.0' }
}

function Version-Publicada {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $r = Invoke-WebRequest -Uri $UrlVersion -UseBasicParsing -TimeoutSec 10
    [version]([string]$r.Content).Trim()
}

function Comprobar-Version([bool]$manual) {
    $titulo = 'Gestor de descargas'
    $actual = Version-Instalada
    try { $nueva = Version-Publicada } catch {
        # Sin internet: volver a intentarlo más tarde
        $script:ProximaComprobacion = (Get-Date).AddHours(1)
        if ($manual) { [void][System.Windows.Forms.MessageBox]::Show('No he podido mirar si hay una versión nueva. Comprueba la conexión a internet.', $titulo, 'OK', 'Warning') }
        return
    }
    $script:ProximaComprobacion = (Get-Date).AddDays(1)
    if ($nueva -le $actual) {
        if ($manual) { [void][System.Windows.Forms.MessageBox]::Show("Ya tienes la última versión ($actual).", $titulo) }
        return
    }
    $r = [System.Windows.Forms.MessageBox]::Show(
        "Hay una versión nueva del Gestor de descargas: $nueva (tienes la $actual).`n`n" +
        "Tus plazos y decisiones se conservan.`n`n¿Actualizar ahora?", $titulo, 'YesNo', 'Question')
    if ($r -eq 'Yes') {
        Anotar "Actualizando de $actual a $nueva"
        Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy RemoteSigned -File `"$(Join-Path $Base 'Actualizar.ps1')`""
    }
}

# ---------- icono junto al reloj ----------
$script:Icono = New-Object System.Windows.Forms.NotifyIcon
$script:Icono.Icon = [System.Drawing.SystemIcons]::Application
$script:Icono.Text = 'Gestor de descargas'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
[void]$menu.Items.Add('Archivos con fecha de borrado', $null, {
    $lista = @($script:Estado.Values | Where-Object Decision -eq 'hasta' | Sort-Object { [datetime]$_.Caduca })
    $texto = if ($lista.Count) {
        ($lista | ForEach-Object { "$(([datetime]$_.Caduca).ToString('dd/MM/yyyy HH:mm'))   $($_.Nombre)" }) -join "`n"
    } else { 'No hay ningún archivo con fecha de borrado.' }
    [void][System.Windows.Forms.MessageBox]::Show($texto, 'Se mandarán a la papelera en esta fecha')
})
[void]$menu.Items.Add('Ver registro de lo que he hecho', $null, { if (Test-Path $LogPath) { Invoke-Item $LogPath } })
[void]$menu.Items.Add('Abrir Descargas', $null, { Invoke-Item $Descargas })
[void]$menu.Items.Add("Buscar actualizaciones (versión $(Version-Instalada))", $null, {
    if ($script:Ocupado) { return }
    $script:Ocupado = $true
    try { Comprobar-Version $true } finally { $script:Ocupado = $false }
})
[void]$menu.Items.Add('-')
[void]$menu.Items.Add('Cerrar el gestor', $null, {
    $script:Icono.Visible = $false
    Anotar 'Gestor cerrado por el usuario'
    [System.Windows.Forms.Application]::Exit()
})
$script:Icono.ContextMenuStrip = $menu
$script:Icono.Visible = $true

# ---------- arranque ----------
$script:Estado = Leer-Estado
Anotar 'Gestor iniciado'

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 5000
$timer.Add_Tick({
    if ($script:Ocupado) { return }
    $script:Ocupado = $true
    try {
        Revisar
        if ((Get-Date) -ge $script:ProximaComprobacion) { Comprobar-Version $false }
    } catch { Anotar "ERROR: $($_.Exception.Message)" } finally { $script:Ocupado = $false }
})
$timer.Start()

[System.Windows.Forms.Application]::Run()
$script:Icono.Dispose()
