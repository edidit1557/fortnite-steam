' Starts fortnite-steam.ps1 (same folder) with no console window, and stays open until it ends,
' so Steam sees the shortcut running exactly as long as the script does.
' wscript.exe has no console of its own; powershell.exe started straight from Steam flashed one.
' Any arguments (-Monitor, from the Startup folder) are passed on to the script.
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
ps1 = fso.BuildPath(fso.GetParentFolderName(WScript.ScriptFullName), "fortnite-steam.ps1")
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ps1 & """"
For Each a In WScript.Arguments
  cmd = cmd & " " & a
Next
WScript.Quit sh.Run(cmd, 0, True)   ' 0 = hidden window, True = wait for it to finish
