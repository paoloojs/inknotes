; InkNotes Windows Installer Script (Inno Setup 6)
; Build from repository root with:
;   iscc /DMyAppVersion=0.3.0 packaging/windows/inknotes.iss
; For prerelease builds (e.g. 0.4.0-rc.1), also pass a numeric VersionInfo version:
;   iscc /DMyAppVersion=0.4.0-rc.1 /DMyAppNumericVersion=0.4.0 packaging/windows/inknotes.iss

#ifndef MyAppVersion
  #define MyAppVersion "1.0.4"
#endif

#ifndef MyAppNumericVersion
  #define MyAppNumericVersion MyAppVersion
#endif

#define MyAppName "InkNotes"
#define MyAppPublisher "InkNotes Contributors"
#define MyAppURL "https://github.com/paoloojs/inknotes"
#define MyAppExeName "ink_notes.exe"

[Setup]
; Stable GUID — never change across releases so in-place upgrades work cleanly.
AppId={{7E8B6C41-9B1F-4C6A-8D9E-3E2A1F4B5C6D}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}/issues
AppUpdatesURL={#MyAppURL}/releases
VersionInfoVersion={#MyAppNumericVersion}
VersionInfoProductVersion={#MyAppNumericVersion}
VersionInfoTextVersion={#MyAppVersion}
VersionInfoProductTextVersion={#MyAppVersion}
VersionInfoProductName={#MyAppName}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} Setup
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
LicenseFile=..\..\LICENSE
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\..\dist
OutputBaseFilename=InkNotes-{#MyAppVersion}-windows-setup
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ChangesAssociations=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Main Flutter runner executable
Source: "..\..\build\windows\x64\runner\Release\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
; MPL-2.0 license and third-party notices (bundled alongside distributed binaries)
Source: "..\..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\NOTICE"; DestDir: "{app}"; Flags: ignoreversion
; All bundled runtime DLLs (flutter_windows.dll, pdfium.dll, sqlite3.dll, plugins) and data\ assets
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Excludes: "*.pdb,*.lib,*.exp,{#MyAppExeName}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Registry]
; Dedicated file association for portable InkNotes archives (.inkpack)
Root: HKA; Subkey: "Software\Classes\.inkpack"; ValueType: string; ValueName: ""; ValueData: "InkNotes.InkPack"; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.inkpack"; ValueType: string; ValueName: "Content Type"; ValueData: "application/x-inknotes-inkpack"; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.inkpack\OpenWithProgids"; ValueType: string; ValueName: "InkNotes.InkPack"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\InkNotes.InkPack"; ValueType: string; ValueName: ""; ValueData: "InkNotes Archive"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\InkNotes.InkPack\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\{#MyAppExeName},0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\InkNotes.InkPack\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey

; Optional "Open with -> InkNotes" registration for .pdf (never overrides the user's default PDF viewer)
Root: HKA; Subkey: "Software\Classes\.pdf\OpenWithProgids"; ValueType: string; ValueName: "InkNotes.PDF"; ValueData: ""; Flags: uninsdeletevalue
Root: HKA; Subkey: "Software\Classes\InkNotes.PDF"; ValueType: string; ValueName: ""; ValueData: "InkNotes PDF Document"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\InkNotes.PDF\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\{#MyAppExeName},0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\InkNotes.PDF\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "{#MyAppName}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".pdf"; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: ".inkpack"; ValueData: ""; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#MyAppExeName}\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Flags: uninsdeletekey

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Clean up install folder if empty (user notebooks in AppData are preserved)
Type: dirifempty; Name: "{app}"
