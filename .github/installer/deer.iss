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
; deer 关闭窗口默认隐藏到托盘而不是退出。若交给 Inno 默认的自动关闭
; （CloseApplications=yes），安装器会向 deer.exe 发关闭请求后一直等待，
; 向导就会卡在 closing。这里关闭自动处理，改由 [Code] 中的
; PrepareToInstall 检测旧进程并明确提示退出或确认强制结束。
CloseApplications=no
RestartApplications=no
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

[Code]
// deer 是否仍在运行（包括隐藏到托盘的情况）。
// 不用窗口类名判断：Flutter 桌面模板的窗口类名是通用的，容易误判其他应用。
function IsDeerRunning(): Boolean;
var
  ResultCode: Integer;
begin
  Result :=
    Exec(
      'powershell.exe',
      '-NoProfile -NonInteractive -WindowStyle Hidden -Command ' +
      '"if (Get-Process -Name ''deer'' -ErrorAction SilentlyContinue) { exit 0 } else { exit 1 }"',
      '', SW_HIDE, ewWaitUntilTerminated, ResultCode) and
    (ResultCode = 0);
end;

// 仅在用户确认后调用。deer 隐藏到托盘时普通关闭会被转成继续隐藏，只能强制结束。
function StopDeer(): Boolean;
var
  ResultCode: Integer;
begin
  Exec(
    'taskkill.exe',
    '/IM deer.exe /F',
    '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(300);
  Result := not IsDeerRunning();
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if IsDeerRunning() then
  begin
    if WizardSilent then
    begin
      Result :=
        'deer is still running. Quit deer (from the system tray if hidden) and run the installer again.';
    end
    else if MsgBox(
      'deer is still running, possibly hidden in the system tray.' + #13#10 +
      'Click Yes to close deer and continue installing. Any file transfers in progress will be interrupted.' + #13#10 +
      'Click No to cancel the installation, quit deer from the system tray, and run the installer again.',
      mbConfirmation, MB_YESNO) <> IDYES then
    begin
      Result :=
        'Setup was cancelled because deer is still running. Quit deer and run the installer again.';
    end
    else if not StopDeer() then
    begin
      Result :=
        'Could not close the running deer. Quit deer from the system tray and run the installer again.';
    end;
  end;
end;
