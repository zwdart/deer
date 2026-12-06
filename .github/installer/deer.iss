; deer Windows 安装向导 (Inno Setup 6)
;
; 由 release.yml 调用，所有变量通过 ISCC 的 /D 参数传入：
;   ISCC.exe /DAppVersion=<版本> /DArch=<x64|arm64> /DIsArm64=<0|1> ^
;     /DSourceDir=<Release 目录绝对路径> ^
;     /DOutputDir=<build\dist 绝对路径> ^
;     /DOutputBaseFilename=<产物名> ^
;     .github\installer\deer.iss
;
; 设计取舍：
;   - 不签名。Inno Setup 生成的 exe 无需证书即可安装，首次运行可能有
;     SmartScreen 提示（点「更多信息 → 仍要运行」）。这比 MSIX 的自签名
;     测试证书对普通用户友好得多——后者双击直接报「包签名不受信任」。
;   - AppId 按架构区分，避免 x64 与 arm64 包互相误判为升级。

#define MyAppName "deer"
#define MyAppPublisher "deer"
#define MyAppURL "https://github.com/zwdart/deer"
#define MyAppExeName "deer.exe"

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef Arch
  #define Arch "x64"
#endif
; ISCC 的 /Dname=value 按字符串定义变量，因此统一用字符串比较
#ifndef IsArm64
  #define IsArm64 "0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\build\dist"
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "deer-setup"
#endif

#if IsArm64 == "1"
  #define MyAppId "{{6E4C8B91-3A7D-4F28-9B15-0D2C8E6A4F73}}"
#else
  #define MyAppId "{{2E7B1C4A-9D3F-4B6E-8A12-5F0C7D9E3B44}}"
#endif

[Setup]
AppId={#MyAppId}
AppName={#MyAppName}
AppVersion={#AppVersion}
AppVerName={#MyAppName} {#AppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName} {#AppVersion}
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
DisableProgramGroupPage=yes
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}
; 不限制架构：arm64 Windows 可通过 x64 模拟运行，放宽兼容性；
; 也不设置 ArchitecturesInstallIn64BitMode，避免旧版 ISCC 无法识别枚举值。

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"

[Files]
; 整个 Flutter Release 目录原样安装：deer.exe + data/ + lib/
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Launch {#MyAppName} now"; Flags: nowait postinstall skipifsilent
