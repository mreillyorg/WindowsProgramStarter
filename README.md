# WindowsProgramStarter


**PROGRAM STARTER 1.0**
A Windows 11 / Windows PowerShell 5.1 (included with Windows) script with GUI to allow starting multiple programs



**GET STARTED**

- Extract all files into a folder, e.g. Documents\ProgramStarter.
Double-click ProgramStarter.cmd.
- Click Add manually or Discover processes to configure applications.
- Use Run checked or Run all not running. Nothing launches automatically.

If Windows PowerShell says the downloaded script is blocked, inspect the
script first.
Right-click ProgramStarter.ps1, choose Properties, and tick Unblock if available.

Alternatively, open PowerShell in that folder and run:
    Unblock-File -LiteralPath .\ProgramStarter.ps1

The **CMD** launcher uses RemoteSigned for this one PowerShell session only; it does not change machine/user policy.

To run manually instead:

    powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File *.\ProgramStarter.ps1

Do not override a work-managed policy. Ask your administrator if necessary.

**CONFIGURING**

Add manually lets you enter a display name, monitored process filename, starter path, optional arguments, and optional working directory. Discover processes lists unique process names in the current Windows session, includes instance counts and accessible executable paths, and prefills the editor. Check that the suggested executable is actually the correct way to launch the application; some apps require an updater, shortcut, script, or special arguments.

Example (illustrative; use your actual paths)

    Display name: My application
    Procss filename: MyApp.exe
    Starter file: C:\Tools\Start-MyApp.cmd Arguments: (optional)
    Start in folder: C:\Tools (optional)

The process filename is the program to detect. The starter file may be a different executable, batch file, PowerShell script, shortcut, or other launchable file with a Windows file association. Use a full path. You can use environment variables such as %**LOCALAPPDATA**% in file/folder paths. Arguments are passed as entered. Quote argument values containing spaces. PowerShell starters use Windows PowerShell and its normal execution policy.

**MAIN WINDOW**
- Green Running: at least one matching process is running in this session.
- Red Not running: no matching process found.
- Amber Starting: launch requested; waiting up to 20 seconds for detection.
- Tick missing selects only currently missing programs.
- Run checked starts checked, missing entries only.
- Run all not running starts missing entries regardless of their checkboxes.
- Refresh updates status immediately; automatic refresh runs every 2.5 sec.
- Highlight a row to edit/remove its entry, or double-click to edit it.
- Removing an entry never stops, deletes or uninstalls the application.

**CONFIGURATION**

The list is saved at:

    %**LOCALAPPDATA**%\ProgramStarter\programs.json

A backup of the previous configuration is kept as programs.json.bak.

Use Open config folder to access these files. The **JSON** can also be edited
manually while the utility is closed, or copied to another computer (adjust
paths as necessary). No administrator rights, external modules, or setup
are required.

**LIMITATIONS**

- Detection is by process filename, not exact executable path or command line.
- Applications that share a process name (e.g. python.exe, java.exe, or multiple profiles) cannot be individually distinguished in this version.
- Processes in other sessions are ignored.
- The utility does not check application responsiveness or kill processes.
- A successful launch request does not guarantee the application started; status reflects detection.
- After 20 seconds a launcher with no matching process is considered missing again.
- For very slow starters, wait before trying again.
- Apps requiring elevation may trigger a normal Windows **UAC** prompt.