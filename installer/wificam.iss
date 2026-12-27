; WifiCam Studio — Windows 11 / 10 Production Installer (Inno Setup 6)
; Self-contained (.NET 10 + Windows App SDK bundled — zero external .NET runtime required).
; Idempotent: detects already-installed Virtual Mic, Virtual Camera COM registration, and
; Windows Firewall rules so upgrades never re-download prerequisites or create duplicate rules.

#define AppName "WifiCam Studio"
#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#define AppPublisher "WifiCam Open Source Contributors"
#define AppURL "https://github.com/sahuadarsh0/wificam"
#define AppExeName "WifiCam.Desktop.exe"

[Setup]
AppId={{B7E4F9A1-6C2D-4F18-9E3A-1D4C5B6E7F80}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
DefaultDirName={autopf}\WifiCam
DefaultGroupName={#AppName}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
CloseApplications=force
RestartApplications=no
AppMutex=Global\WifiCamStudio_SingleInstance_Mutex
OutputBaseFilename=WifiCam-Studio-Setup-{#AppVersion}-x64
SetupIconFile=..\pc-ui\Assets\wificam.ico
UninstallDisplayIcon={app}\{#AppExeName}
LicenseFile=..\LICENSE

[Files]
; Fully self-contained WinUI 3 Desktop Studio Console (.NET 10 + Windows App SDK + XBF/PRI + Rust pc_core_ffi.dll)
Source: "..\pc-ui\bin\x64\Release\net10.0-windows10.0.26100.0\win-x64\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "publish\*"
; Windows 11 Media Foundation Virtual Camera COM DLL (statically linked CRT /MT; dynamic session-scoped)
Source: "..\pc-vcam-mf\build\Release\pc-vcam-mf.dll"; DestDir: "{app}\vcam"; Flags: ignoreversion skipifsourcedoesntexist
; Optional 1-click VB-Audio Virtual Cable helper script
Source: "install-virtual-mic.ps1"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional icons:"
Name: "firewall"; Description: "Allow WifiCam LAN streaming (TCP 7890, UDP 7891) in Windows Firewall"; GroupDescription: "Network:"; Check: NeedsFirewallRules
Name: "virtualmic"; Description: "Install free VB-Audio Virtual Cable (enables Windows Microphone input in Meet / Teams / Zoom)"; GroupDescription: "Audio:"; Flags: unchecked dontinheritcheck; Check: not IsVbCableInstalled

[Run]
; Clean up any legacy DirectShow DLL left over from older versions (v0.1.0-v0.1.4)
Filename: "{sys}\regsvr32.exe"; Parameters: "/s /u ""{app}\vcam\pc-vcam-ds.dll"""; Flags: runhidden; Check: FileExists(ExpandConstant('{app}\vcam\pc-vcam-ds.dll'))
Filename: "{cmd}"; Parameters: "/c del /f /q ""{app}\vcam\pc-vcam-ds.dll"""; Flags: runhidden; Check: FileExists(ExpandConstant('{app}\vcam\pc-vcam-ds.dll'))
; Register Win11 Media Foundation Virtual Camera COM source only if not already registered to this path
Filename: "{sys}\regsvr32.exe"; Parameters: "/s ""{app}\vcam\pc-vcam-mf.dll"""; StatusMsg: "Registering Windows 11 Media Foundation Virtual Camera..."; Flags: runhidden; Check: NeedsVcamRegistration
; Add scoped Windows Defender Firewall rules only if missing (never creates duplicate rules)
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""WifiCam Control (TCP 7890)"" dir=in action=allow protocol=TCP localport=7890 profile=private"; Flags: runhidden; Tasks: firewall; Check: not HasFirewallRule('WifiCam Control (TCP 7890)')
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""WifiCam Media (UDP 7891)"" dir=in action=allow protocol=UDP localport=7891 profile=private"; Flags: runhidden; Tasks: firewall; Check: not HasFirewallRule('WifiCam Media (UDP 7891)')
; Install VB-Audio Virtual Cable only when explicitly selected AND not already installed
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\install-virtual-mic.ps1"""; StatusMsg: "Setting up Virtual Microphone driver (VB-Audio Virtual Cable)..."; Tasks: virtualmic; Check: not IsVbCableInstalled
Filename: "{app}\{#AppExeName}"; Description: "Launch {#AppName}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{sys}\regsvr32.exe"; Parameters: "/s /u ""{app}\vcam\pc-vcam-mf.dll"""; Flags: runhidden; RunOnceId: "UnregMF"; Check: FileExists(ExpandConstant('{app}\vcam\pc-vcam-mf.dll'))
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""WifiCam Control (TCP 7890)"""; Flags: runhidden; RunOnceId: "DelFwTcp"
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""WifiCam Media (UDP 7891)"""; Flags: runhidden; RunOnceId: "DelFwUdp"

[Code]
function HasActiveVbCableEndpoint(SubKeyPath: String; ExpectedEndpoint: String): Boolean;
var
  SubKeys: TArrayOfString;
  I: Integer;
  DeviceKey: String;
  PropsKey: String;
  State: Cardinal;
  Desc: String;
  Adapter: String;
  DescLower: String;
  AdapterLower: String;
begin
  Result := False;
  if not RegGetSubkeyNames(HKLM64, SubKeyPath, SubKeys) then
    Exit;

  for I := 0 to GetArrayLength(SubKeys) - 1 do
  begin
    DeviceKey := SubKeyPath + '\' + SubKeys[I];
    // DEVICE_STATE_ACTIVE = 1 (matches WASAPI EnumAudioEndpoints filter in wasapi_sink.rs)
    if not RegQueryDWordValue(HKLM64, DeviceKey, 'DeviceState', State) then
      Continue;
    if State <> 1 then
      Continue;

    PropsKey := DeviceKey + '\Properties';
    Desc := '';
    Adapter := '';
    RegQueryStringValue(HKLM64, PropsKey, '{a45c254e-df1c-4efd-8020-67d146a850e0},2', Desc);
    RegQueryStringValue(HKLM64, PropsKey, '{b3f8fa53-0004-438e-9003-51a46e139bfc},6', Adapter);

    DescLower := Lowercase(Desc);
    AdapterLower := Lowercase(Adapter);

    // Ignore VB-Cable's secondary 16-channel endpoint
    if (Pos('16ch', DescLower) > 0) or (Pos('16 ch', DescLower) > 0) then
      Continue;

    // Match VB-Audio Virtual Cable adapter directly (survives user-renamed endpoints
    // in mmsys.cpl) or generic VB-Audio adapter paired with the expected endpoint name.
    if (Pos('vb-audio virtual cable', AdapterLower) > 0) or
       (Pos('vbcable', AdapterLower) > 0) or
       (Pos('virtual audio cable', AdapterLower) > 0) or
       ((Pos('vb-audio', AdapterLower) > 0) and (Pos(ExpectedEndpoint, DescLower) > 0)) then
    begin
      Result := True;
      Exit;
    end;
  end;
end;

function IsVbCableInstalled(): Boolean;
begin
  // Require active MMDevices render + capture endpoints instead of trusting
  // Services\VBAudioVACMME alone (stale/orphaned keys cause false positives).
  Result :=
    HasActiveVbCableEndpoint('SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render', 'cable input') and
    HasActiveVbCableEndpoint('SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture', 'cable output');
end;

function NeedsVcamRegistration(): Boolean;
var
  DllPath: String;
  RegPath: String;
begin
  DllPath := ExpandConstant('{app}\vcam\pc-vcam-mf.dll');
  if not FileExists(DllPath) then
  begin
    Result := False;
    Exit;
  end;
  if RegQueryStringValue(HKCR64, 'CLSID\{B7E4F9A1-6C2D-4F18-9E3A-1D4C5B6E7F80}\InprocServer32', '', RegPath) then
  begin
    Result := CompareText(Trim(RegPath), DllPath) <> 0;
  end
  else
  begin
    Result := True;
  end;
end;

function HasFirewallRule(RuleName: String): Boolean;
var
  Names: TArrayOfString;
  I: Integer;
  Val: String;
  Needle: String;
begin
  Result := False;
  Needle := 'Name=' + RuleName + '|';
  if RegGetValueNames(HKLM64, 'SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\FirewallRules', Names) then
  begin
    for I := 0 to GetArrayLength(Names) - 1 do
    begin
      if RegQueryStringValue(HKLM64, 'SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\FirewallRules', Names[I], Val) then
      begin
        if Pos(Needle, Val) > 0 then
        begin
          Result := True;
          Exit;
        end;
      end;
    end;
  end;
end;

function NeedsFirewallRules(): Boolean;
begin
  Result := (not HasFirewallRule('WifiCam Control (TCP 7890)')) or (not HasFirewallRule('WifiCam Media (UDP 7891)'));
end;
