; Inno Setup script: builds Reelshelf-Setup.exe, a normal Windows installer (Start menu shortcut, uninstaller).
; The release workflow runs it after "flutter build windows":  iscc /DAppVersion=1.0.7 installer\reelshelf.iss

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#define AppExe "reelshelf_app.exe"

[Setup]
AppId={{6E1B2D0C-4F0A-4C5B-9C55-0A1B2C3D4E5F}
AppName=Reelshelf
AppVersion={#AppVersion}
AppPublisher=Reelshelf
; Installs for the current user, so no administrator prompt is needed.
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\Reelshelf
DefaultGroupName=Reelshelf
DisableProgramGroupPage=yes
OutputDir=..
OutputBaseFilename=Reelshelf-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\{#AppExe}

[Files]
; Everything from the Flutter Release folder (the exe needs its DLLs and data folder).
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\Reelshelf"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\Reelshelf"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Run]
Filename: "{app}\{#AppExe}"; Description: "Start Reelshelf"; Flags: nowait postinstall skipifsilent
