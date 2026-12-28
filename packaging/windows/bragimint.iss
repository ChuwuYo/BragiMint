#ifndef MyAppName
  #define MyAppName "BragiMint"
#endif
#ifndef MyAppVersion
  #define MyAppVersion "0.3.5"
#endif
#ifndef MyAppVersionInfo
  #define MyAppVersionInfo MyAppVersion + ".0"
#endif
#ifndef MyAppPublisher
  #define MyAppPublisher "ChuwuYo"
#endif
#ifndef MyAppURL
  #define MyAppURL "https://github.com/ChuwuYo/BragiMint"
#endif
#ifndef MyAppExeName
  #define MyAppExeName "bragimint.exe"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "BragiMint-windows-x64-setup"
#endif

#ifdef ChineseSimplifiedFile
  #define HasChineseSimplified 1
#else
  #if FileExists(CompilerPath + "Languages\ChineseSimplified.isl")
    #define HasChineseSimplified 1
    #define ChineseSimplifiedFile "compiler:Languages\ChineseSimplified.isl"
  #endif
#endif

[Setup]
AppId={{7F547AC6-3901-4886-AD18-745373FE7704}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}/issues
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={autopf}\{#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName}
VersionInfoVersion={#MyAppVersionInfo}
VersionInfoCompany={#MyAppPublisher}
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#MyAppVersion}
CloseApplications=yes
RestartApplications=no
ShowLanguageDialog=auto
UsePreviousAppDir=yes
UsePreviousLanguage=yes
UsePreviousTasks=yes
ChangesEnvironment=no
OutputBaseFilename={#OutputBaseFilename}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
#ifdef HasChineseSimplified
Name: "chinesesimplified"; MessagesFile: "{#ChineseSimplifiedFile}"
#endif

[CustomMessages]
english.CreateDesktopIcon=Create a &desktop shortcut
english.AdditionalIcons=Additional shortcuts:
#ifdef HasChineseSimplified
chinesesimplified.CreateDesktopIcon=创建桌面快捷方式(&D)
chinesesimplified.AdditionalIcons=附加快捷方式:
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent runasoriginaluser
Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Flags: nowait runasoriginaluser; Check: ShouldRelaunchAfterUpdate

[Code]
function ShouldRelaunchAfterUpdate(): Boolean;
begin
  Result := WizardSilent() and (ExpandConstant('{param:RELAUNCH|0}') = '1');
end;

[UninstallDelete]
Type: filesandordirs; Name: "{localappdata}\{#MyAppName}"
Type: filesandordirs; Name: "{userappdata}\{#MyAppName}"
Type: files; Name: "{%TEMP|{localappdata}\Temp}\bragimint_amll_ttml_index.jsonl"
Type: files; Name: "{%TMP|{localappdata}\Temp}\bragimint_amll_ttml_index.jsonl"
Type: files; Name: "{localappdata}\Temp\bragimint_amll_ttml_index.jsonl"
Type: dirifempty; Name: "{app}"
