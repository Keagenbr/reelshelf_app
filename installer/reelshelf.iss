; Inno Setup script for the Reelshelf Windows installer.
; Build:  iscc /DAppVersion=2.0.3 installer\reelshelf.iss   (run from the repo root)
; Output: Reelshelf-setup.exe in the repo root.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#define AppName "Reelshelf"
#define AppExe "reelshelf_app.exe"

[Setup]
; A fixed id lets a new installer recognise and upgrade an existing install.
AppId={{6F1B2C7E-3A54-4D0B-9E1A-5E1F0C8A7D21}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Reelshelf
; Per-user install: no admin prompt, and the in-app updater can replace files without elevation.
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\{#AppExe}
; Paths below are relative to this .iss file; the repo root is one folder up.
SourceDir=..
OutputDir=.
OutputBaseFilename=Reelshelf-setup
SetupIconFile=windows\runner\resources\app_icon.ico
; Branded wizard pictures (made by installer\make_images.py), one per display scale.
WizardStyle=modern
WizardImageFile=installer\images\wizard-100.bmp,installer\images\wizard-125.bmp,installer\images\wizard-150.bmp,installer\images\wizard-200.bmp
WizardSmallImageFile=installer\images\small-100.bmp,installer\images\small-125.bmp,installer\images\small-150.bmp,installer\images\small-200.bmp
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Close the running app during an update, and start it again afterwards.
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Messages]
WelcomeLabel1=Welcome to Reelshelf
WelcomeLabel2=This installs Reelshelf, your shelf for downloaded movies and series, on your computer.%n%nYour library, wishlist and watch history are kept in your user profile, so updating or reinstalling never removes them.
FinishedHeadingLabel=Reelshelf is ready
FinishedLabelNoIcons=Reelshelf has been installed. Open it to scan your video folders.

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
; Everything Flutter built: the exe plus its DLLs and data folder.
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
; Normal installs: tick-box on the last page.
Filename: "{app}\{#AppExe}"; Description: "Open Reelshelf"; Flags: nowait postinstall skipifsilent
; Silent installs (used by the in-app updater): relaunch automatically.
Filename: "{app}\{#AppExe}"; Flags: nowait; Check: WizardSilent
