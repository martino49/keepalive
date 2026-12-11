' KeepAlive.vbs - silent launcher: starts the GUI with no console window at all.
' The .bat and the Windows startup shortcut call this so no cmd or PowerShell
' window hangs around for the whole session. WScript.Shell.Run with window
' style 0 hides even the PowerShell console; bWaitOnReturn=False lets the
' caller (the .bat, the shortcut) finish immediately.
Set shell = CreateObject("WScript.Shell")
psPath = Replace(WScript.ScriptFullName, WScript.ScriptName, "KeepAliveUI.ps1")

' forward any arguments (e.g. the -StartOnLaunch flag from the startup shortcut)
args = ""
If WScript.Arguments.Count > 0 Then
    For Each a In WScript.Arguments
        args = args & " " & a
    Next
End If

shell.Run "powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & psPath & """" & args, 0, False