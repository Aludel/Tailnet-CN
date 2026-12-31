#ifndef AppVersion
  #error Build with packaging\windows\Package.ps1
#endif

[Setup]
AppId=org.tailnetcn.panel
AppName=Tailnet 中文
AppVersion={#AppVersion}
AppPublisher=Tailnet CN contributors
AppPublisherURL=https://github.com/Aludel/Tailnet-CN
AppSupportURL=https://github.com/Aludel/Tailnet-CN/issues
AppUpdatesURL=https://github.com/Aludel/Tailnet-CN/releases
VersionInfoVersion={#AppVersion}.0
VersionInfoProductName=Tailnet 中文
VersionInfoDescription=Tailnet 中文 安装程序
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
DefaultDirName={localappdata}\Programs\TailnetCN
DisableProgramGroupPage=yes
DisableWelcomePage=no
DisableDirPage=auto
WizardStyle=modern
ShowLanguageDialog=no
UninstallDisplayIcon={app}\TailnetCN.exe
SetupIconFile=..\..\build\windows\icons\TailnetCN.ico
OutputDir=..\..\build\release
OutputBaseFilename=Tailnet-CN-{#AppVersion}-Windows-x64-Setup
Compression=lzma2
SolidCompression=yes
SetupLogging=no
CloseApplications=no
RestartApplications=no

[Languages]
Name: "zhcn"; MessagesFile: "..\..\build\windows\ChineseSimplified.isl"

[Messages]
WelcomeLabel1=安装 Tailnet 中文
WelcomeLabel2=安装程序将为当前用户安装 Tailnet 中文 {#AppVersion}，并在开始菜单添加快捷方式。%n%n请先退出旧版中文面板。安装程序会保留官方 Tailscale 客户端和现有网络设置。%n%n使用前请安装官方 Tailscale 客户端并登录。中文词库已内置，离线机翻运行库与模型需另行准备。

[Tasks]
Name: "desktopicon"; Description: "在桌面创建快捷方式"; Flags: unchecked

[Files]
Source: "..\..\build\windows\TailnetCN.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\build\windows\Offline\Translate.py"; DestDir: "{app}\Offline"; Flags: ignoreversion
Source: "..\..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Tailnet 中文"; Filename: "{app}\TailnetCN.exe"; WorkingDir: "{app}"
Name: "{userdesktop}\Tailnet 中文"; Filename: "{app}\TailnetCN.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\TailnetCN.exe"; Description: "打开 Tailnet 中文"; Flags: nowait postinstall skipifsilent unchecked

[Code]
function InitializeSetup(): Boolean;
begin
  Result := IsDotNetInstalled(net48, 0);
  if not Result then
    SuppressibleMsgBox('请先安装 Microsoft .NET Framework 4.8 或更高版本，再运行本安装程序。', mbError, MB_OK, IDOK);
end;
