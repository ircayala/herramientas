' Arranca el Gestor de descargas sin mostrar ninguna ventana de consola
Set sh = CreateObject("WScript.Shell")
carpeta = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
sh.Run "powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File """ & carpeta & "\GestorDescargas.ps1""", 0, False
