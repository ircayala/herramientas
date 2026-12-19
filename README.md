# Herramientas

Pequeños programas para Windows, uno por carpeta.

## Instalar

Abre PowerShell, pega esta línea y pulsa Enter:

```powershell
irm https://raw.githubusercontent.com/ircayala/herramientas/main/instalar.ps1 | iex
```

## Programas

- **gestor-descargas**: cuando termina una descarga, pregunta si borrarla, conservarla un tiempo, guardarla en Documentos (Personal o Trabajo) o dejarla siempre. Cuando acaba el plazo, la manda a la papelera de reciclaje. Avisa cuando hay una versión nueva.

## Publicar una versión nueva

1. Cambiar el programa.
2. Subir el número de `gestor-descargas/programa/version.txt`.
3. Hacer commit y push. Cada ordenador avisará en un máximo de un día.

Este repositorio es público: no subir contraseñas, datos personales ni archivos `estado.json`, `config.json` o `registro.txt`.
