<#
================================================================================
 Windows 11 App & System Manager
 ------------------------------------------------------------------------------
 A single-file PowerShell + WPF application that inventories EVERY app on the
 machine (desktop/registry x64 + x86, per-user, MSI, Microsoft Store / MSIX,
 provisioned system apps), updates them through winget and the Store, and
 uninstalls them with guard rails around the components that would break
 Windows if removed.

 Also included: startup + services audit, OS health / disk report, and a
 leftover-file cleaner that quarantines before it deletes.

 Usage : double-click Run-AppManager.bat
   or  : powershell -NoProfile -ExecutionPolicy Bypass -STA -File .\WinAppManager.ps1
 Needs : Windows 10/11, PowerShell 5.1+, administrator (it self-elevates)
================================================================================
#>
#Requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$Elevated
)

# ------------------------------------------------------------------ bootstrap
$ErrorActionPreference = 'Stop'
$script:AppRoot  = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Definition }
$script:LogDir   = Join-Path $script:AppRoot 'AppManager-Data\Logs'
$script:BackupDir= Join-Path $script:AppRoot 'AppManager-Data\Backups'
$script:QuarDir  = Join-Path $script:AppRoot 'AppManager-Data\Quarantine'
foreach ($d in @($script:LogDir, $script:BackupDir, $script:QuarDir)) {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}
$script:LogFile = Join-Path $script:LogDir ("AppManager_{0:yyyy-MM-dd}.log" -f (Get-Date))

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = "{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}" -f (Get-Date), $Level, $Message
    try { Add-Content -Path $script:LogFile -Value $line -Encoding UTF8 } catch { }
    Write-Verbose $line
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

# self-elevate once
if (-not (Test-IsAdmin) -and -not $Elevated) {
    try {
        $psi = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$($MyInvocation.MyCommand.Path)`" -Elevated"
        Start-Process -FilePath 'powershell.exe' -ArgumentList $psi -Verb RunAs | Out-Null
        return
    } catch {
        [void][System.Reflection.Assembly]::LoadWithPartialName('System.Windows.Forms')
        [System.Windows.Forms.MessageBox]::Show(
            "Administrator rights were declined. The tool will run, but system apps, machine-wide uninstalls and service changes will not be available.",
            'Windows 11 App Manager', 'OK', 'Warning') | Out-Null
    }
}
$script:IsAdmin = Test-IsAdmin
Write-Log "Session started. Admin=$($script:IsAdmin) User=$env:USERNAME Host=$env:COMPUTERNAME"

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

# ------------------------------------------------------------- typed row model
if (-not ('WAM.AppItem' -as [type])) {
Add-Type -TypeDefinition @'
using System.ComponentModel;
namespace WAM {
    public class Row : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        protected void OnPC(string n) {
            PropertyChangedEventHandler h = PropertyChanged;
            if (h != null) { h(this, new PropertyChangedEventArgs(n)); }
        }
        private bool _selected;
        public bool Selected {
            get { return _selected; }
            set { _selected = value; OnPC("Selected"); }
        }
        // Plain-English safety rating shown to the user: Safe / Careful / Risky
        private string _safety;
        public string Safety {
            get { return _safety; }
            set { _safety = value; OnPC("Safety"); }
        }
        private string _plain;
        public string Plain {
            get { return _plain; }
            set { _plain = value; OnPC("Plain"); }
        }
    }
    public class AppItem : Row {
        public string Name { get; set; }
        public string Version { get; set; }
        public string Publisher { get; set; }
        public string Source { get; set; }
        public string Scope { get; set; }
        public string Arch { get; set; }
        private double _sizeMB;
        public double SizeMB { get { return _sizeMB; } set { _sizeMB = value; OnPC("SizeMB"); } }
        public string Installed { get; set; }
        public bool   IsProtected { get; set; }
        public bool   IsSystem { get; set; }
        public string Risk { get; set; }
        public string InstallLocation { get; set; }
        public string UninstallString { get; set; }
        public string QuietUninstall { get; set; }
        public string PackageFullName { get; set; }
        public string RawName { get; set; }
        public string RegKey { get; set; }
        public string WingetId { get; set; }
        public string Available { get; set; }
        public string Manager { get; set; }
        public string Extra { get; set; }
    }
    public class UpdateItem : Row {
        public string Name { get; set; }
        public string Id { get; set; }
        public string Current { get; set; }
        public string Available { get; set; }
        public string Source { get; set; }
    }
    public class StartupItem : Row {
        public string Kind { get; set; }
        public string Name { get; set; }
        public string State { get; set; }
        public string StartMode { get; set; }
        public string Command { get; set; }
        public string Location { get; set; }
        public bool   IsProtected { get; set; }
        public string Risk { get; set; }
        public string Advice { get; set; }
        public string RegPath { get; set; }
        public string ValueName { get; set; }
        public string ServiceName { get; set; }
        public string TaskPath { get; set; }
        public string FilePath { get; set; }
    }
    public class TaskItem : Row {
        public string Name { get; set; }
        public string Detail { get; set; }
        public string Impact { get; set; }
        public string Key { get; set; }
        private string _result;
        public string Result { get { return _result; } set { _result = value; OnPC("Result"); } }
        private double _sizeMB;
        public double SizeMB { get { return _sizeMB; } set { _sizeMB = value; OnPC("SizeMB"); } }
    }
    public class TweakItem : Row {
        public string Category { get; set; }
        public string Name { get; set; }
        public string Detail { get; set; }
        public string Effect { get; set; }
        public string Key { get; set; }
        public bool   MakesManaged { get; set; }
        private string _state;
        public string State { get { return _state; } set { _state = value; OnPC("State"); } }
        private string _result;
        public string Result { get { return _result; } set { _result = value; OnPC("Result"); } }
    }
    public class CleanupItem : Row {
        public string Category { get; set; }
        public string Name { get; set; }
        public double SizeMB { get; set; }
        public string LastWrite { get; set; }
        public string Reason { get; set; }
        public string Path { get; set; }
        public string Action { get; set; }
    }
}
'@
}

# ---------------------------------------------------------- native memory API
if (-not ('WAM.Mem' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace WAM {
    public static class Mem {
        [StructLayout(LayoutKind.Sequential, Pack = 1)]
        public struct TOKPRIV1LUID { public int Count; public long Luid; public int Attr; }

        [DllImport("ntdll.dll")]
        private static extern uint NtSetSystemInformation(int InfoClass, IntPtr Info, int Length);
        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool OpenProcessToken(IntPtr h, uint acc, out IntPtr tok);
        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool LookupPrivilegeValue(string host, string name, out long luid);
        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool AdjustTokenPrivileges(IntPtr tok, bool disall, ref TOKPRIV1LUID newst, int len, IntPtr prev, IntPtr rel);
        [DllImport("kernel32.dll")]
        private static extern IntPtr GetCurrentProcess();
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetSystemFileCacheSize(IntPtr min, IntPtr max, int flags);
        [DllImport("psapi.dll")]
        private static extern int EmptyWorkingSet(IntPtr hProcess);

        private const int  SystemMemoryListInformation = 0x50;
        private const uint TOKEN_ADJUST_PRIVILEGES = 0x0020;
        private const uint TOKEN_QUERY             = 0x0008;
        private const int  SE_PRIVILEGE_ENABLED    = 0x0002;

        public static bool EnablePrivilege(string name) {
            try {
                IntPtr tok;
                if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, out tok)) return false;
                TOKPRIV1LUID tp = new TOKPRIV1LUID();
                tp.Count = 1; tp.Attr = SE_PRIVILEGE_ENABLED;
                if (!LookupPrivilegeValue(null, name, out tp.Luid)) return false;
                return AdjustTokenPrivileges(tok, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
            } catch { return false; }
        }

        // 2 = empty working sets, 3 = flush modified page list,
        // 4 = purge standby list, 5 = purge low-priority standby list
        public static string MemoryCommand(int command) {
            EnablePrivilege("SeProfileSingleProcessPrivilege");
            EnablePrivilege("SeIncreaseQuotaPrivilege");
            IntPtr p = IntPtr.Zero;
            try {
                p = Marshal.AllocHGlobal(sizeof(int));
                Marshal.WriteInt32(p, command);
                uint r = NtSetSystemInformation(SystemMemoryListInformation, p, sizeof(int));
                if (r == 0) return "OK";
                return "NTSTATUS 0x" + r.ToString("X8");
            } catch (Exception ex) {
                return "error: " + ex.Message;
            } finally {
                if (p != IntPtr.Zero) Marshal.FreeHGlobal(p);
            }
        }

        public static int TrimAllWorkingSets() {
            EnablePrivilege("SeDebugPrivilege");
            int n = 0;
            foreach (System.Diagnostics.Process pr in System.Diagnostics.Process.GetProcesses()) {
                try { if (EmptyWorkingSet(pr.Handle) != 0) n++; } catch { }
                finally { try { pr.Dispose(); } catch { } }
            }
            return n;
        }

        public static string ClearFileSystemCache() {
            if (!EnablePrivilege("SeIncreaseQuotaPrivilege")) return "could not take SeIncreaseQuotaPrivilege";
            bool ok = SetSystemFileCacheSize(new IntPtr(-1), new IntPtr(-1), 0);
            return ok ? "OK" : ("win32 error " + Marshal.GetLastWin32Error());
        }
    }
}
'@
}

# ============================================================================
#  WORKER LIBRARY
#  Kept as text so it can be injected verbatim into background runspaces
#  (the UI stays responsive while these run) and also dot-sourced here.
# ============================================================================
$script:Lib = @'
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

# --- names that must never be uninstalled: removing them breaks Windows ------
$WAMProtectedPkg = @(
    'Microsoft.WindowsStore','Microsoft.StorePurchaseApp','Microsoft.DesktopAppInstaller',
    'Microsoft.VCLibs','Microsoft.NET.Native','Microsoft.UI.Xaml','Microsoft.WindowsAppRuntime',
    'Microsoft.Services.Store.Engagement','Microsoft.SecHealthUI','Microsoft.AAD.BrokerPlugin',
    'Microsoft.AccountsControl','Microsoft.AsyncTextService','Microsoft.CredDialogHost',
    'Microsoft.ECApp','Microsoft.LockApp','Microsoft.Win32WebViewHost',
    'Microsoft.Windows.ShellExperienceHost','Microsoft.Windows.StartMenuExperienceHost',
    'Microsoft.Windows.CloudExperienceHost','Microsoft.Windows.Search','Microsoft.Windows.Apprep.ChxApp',
    'Microsoft.Windows.AssignedAccessLockApp','Microsoft.Windows.CapturePicker',
    'Microsoft.Windows.ContentDeliveryManager','Microsoft.Windows.NarratorQuickStart',
    'Microsoft.Windows.OOBENetworkCaptivePortal','Microsoft.Windows.OOBENetworkConnectionFlow',
    'Microsoft.Windows.ParentalControls','Microsoft.Windows.PeopleExperienceHost',
    'Microsoft.Windows.PinningConfirmationDialog','Microsoft.Windows.PrintQueueActionCenter',
    'Microsoft.Windows.SecureAssessmentBrowser','Microsoft.Windows.XGpuEjectDialog',
    'Microsoft.XboxGameCallableUI','Microsoft.MicrosoftEdge','Microsoft.MicrosoftEdgeDevToolsClient',
    'MicrosoftWindows.Client.CBS','MicrosoftWindows.Client.Core','MicrosoftWindows.Client.FileExp',
    'MicrosoftWindows.Client.WebExperience','MicrosoftWindows.UndockedDevKit',
    'MicrosoftWindows.LKG','Windows.CBSPreview','Windows.PrintDialog','Windows.immersivecontrolpanel',
    'NcsiUwpApp','1527c705-839a-4832-9118-54d4Bd6a0c89','c5e2524a-ea46-4f67-841f-6a9465d9d515',
    'E2A4F912-2574-4A75-9BB0-0D023378592B','F46D4000-FD22-4DB4-AC8E-4E1DDDE828FE',
    'InputApp','Microsoft.Windows.Client.CBS','Microsoft.WindowsTerminal'
)

# --- desktop programs that are runtimes / drivers / servicing, not user apps -
$WAMProtectedRegex = '(?i)(' +
  'microsoft visual c\+\+ .*(redistributable|runtime|additional|minimum)|' +
  '\.net (framework|runtime|host|sdk|desktop runtime|core)|' +
  'windows software development kit|windows app sdk|' +
  'microsoft edge (update|webview2)|' +
  'update for (windows|microsoft)|security update|servicing stack|hotfix|' +
  'windows driver package|driver package|' +
  'intel\(r\) (chipset|management engine|graphics|serial io|trusted|dynamic|processor)|' +
  'nvidia (graphics driver|hd audio|physx|frameview)|' +
  'amd (chipset|software|ryzen)|realtek (audio|high definition)|' +
  'microsoft app installer|windows package manager|' +
  'microsoft update health tools|windows setup remediations|' +
  'microsoft onedrive setup|kb\d{6,}' +
  ')'

# --- services that must keep running ----------------------------------------
$WAMProtectedSvc = @(
    'RpcSs','RpcEptMapper','DcomLaunch','LSM','Power','ProfSvc','Themes','AudioEndpointBuilder',
    'Audiosrv','BFE','MpsSvc','WinDefend','SecurityHealthService','wscsvc','EventLog','PlugPlay',
    'Schedule','SamSs','CryptSvc','Dhcp','Dnscache','nsi','NlaSvc','netprofm','Winmgmt','UserManager',
    'SystemEventsBroker','TimeBrokerSvc','StateRepository','TokenBroker','CoreMessagingRegistrar',
    'DeviceInstall','DsmSvc','WpnService','ShellHWDetection','gpsvc','KeyIso','TrustedInstaller',
    'wuauserv','BITS','StorSvc','WdiServiceHost','SENS','EventSystem','FontCache','TextInputManagementService'
)

# Report progress to the UI. $Prog is the synchronized hashtable handed to every job.
function WAM-P {
    param($Prog, [int]$Done = 0, [int]$Total = 0, [string]$Text = '')
    if (-not $Prog) { return }
    try {
        $Prog['Done'] = $Done
        $Prog['Total'] = $Total
        if ($Text) { $Prog['Text'] = $Text }
    } catch { }
}

function WAM-Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function WAM-FolderSize {
    param([string]$Path, [int]$MaxSeconds = 8)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return 0 }
    $sw = [Diagnostics.Stopwatch]::StartNew(); $total = 0
    try {
        foreach ($f in [IO.Directory]::EnumerateFiles($Path, '*', [IO.SearchOption]::AllDirectories)) {
            try { $total += (New-Object IO.FileInfo $f).Length } catch { }
            if ($sw.Elapsed.TotalSeconds -gt $MaxSeconds) { break }
        }
    } catch { }
    [math]::Round($total / 1MB, 1)
}

# ---------------------------------------------------------------------------
#  FULL APPLICATION INVENTORY
# ---------------------------------------------------------------------------
function WAM-Get-Features {
    $out = New-Object System.Collections.Generic.List[object]
    if (-not (WAM-Test-Admin)) { return ,$out }
    $feats = @(Get-WindowsOptionalFeature -Online -ErrorAction SilentlyContinue)
    $fi = 0
    foreach ($f in $feats) {
        $fi++
        if (($fi % 10) -eq 0) { WAM-P $Prog $fi $feats.Count 'Reading Windows optional features' }
        if (-not $f.FeatureName) { continue }
        $i = New-Object WAM.AppItem
        $i.Name      = $f.FeatureName
        $i.RawName   = $f.FeatureName
        $i.Version   = [string]$f.State
        $i.Publisher = 'Microsoft Windows'
        $i.Source    = 'Windows feature'
        $i.Scope     = 'Machine'
        $i.IsSystem  = $true
        $i.IsProtected = ($f.FeatureName -match '(?i)^(NetFx|MSRDC|Printing-Foundation|SearchEngine|Windows-Defender|MediaPlayback|WCF-)')
        $i.Risk = if ($f.State -ne 'Enabled') { 'Not enabled - nothing to remove' }
                  elseif ($i.IsProtected) { 'Core Windows feature - other software may depend on it' }
                  else { 'Optional feature - turning it off removes that capability' }
        $i.Safety = if ($f.State -ne 'Enabled') { 'Safe' } elseif ($i.IsProtected) { 'Risky' } else { 'Careful' }
        $i.Plain  = 'An optional part of Windows you can switch on or off, like the old Internet Explorer engine or Hyper-V.'
        $out.Add($i)
    }
    WAM-P $Prog 0 0 'Reading Windows on-demand capabilities...'
    $caps = @(Get-WindowsCapability -Online -ErrorAction SilentlyContinue)
    $ci = 0
    foreach ($c in $caps) {
        $ci++
        if (($ci % 20) -eq 0) { WAM-P $Prog $ci $caps.Count 'Reading Windows capabilities' }
        if (-not $c.Name -or $c.State -ne 'Installed') { continue }
        $i = New-Object WAM.AppItem
        $i.Name      = ($c.Name -split '~')[0]
        $i.RawName   = $c.Name
        $i.Version   = [string]$c.State
        $i.Publisher = 'Microsoft Windows'
        $i.Source    = 'Windows capability'
        $i.Scope     = 'Machine'
        $i.IsSystem  = $true
        $i.IsProtected = ($c.Name -match '(?i)^(Language\.|Windows\.Client\.ShellComponents|OpenSSH\.Client)')
        $i.Risk      = 'On-demand Windows component - re-installable from Windows Update'
        $i.Safety    = if ($i.IsProtected) { 'Risky' } else { 'Careful' }
        $i.Plain     = 'An extra Windows component such as a language pack, handwriting support or OpenSSH. Windows Update can put it back.'
        $out.Add($i)
    }
    ,$out
}

function WAM-Get-Apps {
    param([bool]$IncludeFeatures = $false, [bool]$IncludeCli = $true)
    $out  = New-Object System.Collections.Generic.List[object]
    $seen = New-Object System.Collections.Generic.HashSet[string]

    $keys = @(
        @{ P='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall';              S='Machine'; A='x64' },
        @{ P='HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall';  S='Machine'; A='x86' },
        @{ P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall';              S='User';    A='x64' },
        @{ P='HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall';  S='User';    A='x86' }
    )

    $allSubs = @()
    foreach ($k in $keys) {
        if (-not (Test-Path $k.P)) { continue }
        $allSubs += ,@($k, @(Get-ChildItem -Path $k.P -ErrorAction SilentlyContinue))
    }
    $regTotal = ($allSubs | ForEach-Object { $_[1].Count } | Measure-Object -Sum).Sum
    $regDone = 0

    foreach ($pair in $allSubs) {
        $k = $pair[0]
        foreach ($sub in $pair[1]) {
            $regDone++
            if (($regDone % 15) -eq 0) { WAM-P $Prog $regDone $regTotal "Reading installed programs from the registry ($($k.S) $($k.A))" }
            $i = Get-ItemProperty -Path $sub.PSPath -ErrorAction SilentlyContinue
            if (-not $i -or -not $i.DisplayName) { continue }
            $name = ([string]$i.DisplayName).Trim()
            if (-not $name) { continue }

            $sysComp = ($i.SystemComponent -eq 1)
            $isWinUpd = ($i.ParentKeyName -eq 'OperatingSystem') -or ($sub.PSChildName -match '^KB\d{6,}$')

            $installed = ''
            if ($i.InstallDate -and ($i.InstallDate -match '^\d{8}$')) {
                try { $installed = ([datetime]::ParseExact([string]$i.InstallDate,'yyyyMMdd',$null)).ToString('yyyy-MM-dd') } catch { }
            }

            $size = 0.0
            if ($i.EstimatedSize) { $size = [math]::Round(([double]$i.EstimatedSize) / 1024, 1) }

            $u  = [string]$i.UninstallString
            $qu = [string]$i.QuietUninstallString

            $item = New-Object WAM.AppItem
            $item.Name            = $name
            $item.RawName         = $name
            $item.Version         = [string]$i.DisplayVersion
            $item.Publisher       = [string]$i.Publisher
            $item.Source          = 'Desktop'
            $item.Scope           = $k.S
            $item.Arch            = $k.A
            $item.SizeMB          = $size
            $item.Installed       = $installed
            $item.InstallLocation = [string]$i.InstallLocation
            $item.UninstallString = $u
            $item.QuietUninstall  = $qu
            $item.RegKey          = [string]$sub.PSPath
            $item.IsSystem        = ($sysComp -or $isWinUpd -or ($name -match $WAMProtectedRegex))

            if (-not $u -and -not $qu)                 { $item.IsProtected = $true;  $item.Risk = 'No uninstaller registered'; $item.Plain = 'Windows has no way to uninstall this. Removing its folder from the Free up space tab is the only option.' }
            elseif ($name -match $WAMProtectedRegex)   { $item.IsProtected = $true;  $item.Risk = 'Runtime / driver / Windows servicing'; $item.Plain = 'This is a shared building block - a driver, or a runtime that other programs need to start. Other software will break if you remove it.' }
            elseif ($isWinUpd)                         { $item.IsProtected = $true;  $item.Risk = 'Windows update package'; $item.Plain = 'Part of a Windows update. Leave it alone.' }
            else                                       { $item.IsProtected = $false; $item.Risk = 'Safe to remove'; $item.Plain = 'A normal program you or your PC maker installed. Removing it only removes that program.' }
            $item.Safety = if ($item.IsProtected) { 'Risky' } elseif ($item.IsSystem) { 'Careful' } else { 'Safe' }

            $sig = "$name|$($item.Version)|$($k.A)|$($k.S)"
            if ($seen.Add($sig)) { $out.Add($item) }
        }
    }
    WAM-P $Prog $regTotal $regTotal 'Registry scan complete'

    # ---- Microsoft Store / MSIX ------------------------------------------
    $prov = @{}
    try {
        foreach ($p in (Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)) {
            if ($p.DisplayName) { $prov[$p.DisplayName] = $p.PackageName }
        }
    } catch { }

    $appxParams = @{ ErrorAction = 'SilentlyContinue' }
    if (WAM-Test-Admin) { $appxParams['AllUsers'] = $true }
    WAM-P $Prog 0 0 'Enumerating Microsoft Store / MSIX packages...'
    $appxAll = @(Get-AppxPackage @appxParams)
    $ax = 0
    foreach ($p in $appxAll) {
        $ax++
        if (($ax % 5) -eq 0) { WAM-P $Prog $ax $appxAll.Count 'Reading Microsoft Store / MSIX packages' }
        if (-not $p.Name) { continue }

        $pub = $p.Publisher
        if ($pub -match 'CN=([^,]+)') { $pub = $Matches[1] }

        $nonRemovable = $false
        try { if ($p.PSObject.Properties['NonRemovable']) { $nonRemovable = [bool]$p.NonRemovable } } catch { }

        $isProt = $nonRemovable -or $p.IsFramework
        if (-not $isProt) {
            foreach ($pn in $WAMProtectedPkg) { if ($p.Name -like "$pn*") { $isProt = $true; break } }
        }

        $item = New-Object WAM.AppItem
        $item.Name            = $p.Name
        $item.RawName         = $p.Name
        $item.Version         = [string]$p.Version
        $item.Publisher       = $pub
        $item.Source          = if ($prov.ContainsKey($p.Name)) { 'Store (provisioned)' } else { 'Store' }
        $item.Scope           = if ($appxParams.ContainsKey('AllUsers')) { 'All users' } else { 'User' }
        $item.Arch            = [string]$p.Architecture
        $item.Installed       = ''
        $item.InstallLocation = [string]$p.InstallLocation
        $item.PackageFullName = [string]$p.PackageFullName
        $item.IsSystem        = ($p.SignatureKind -eq 'System') -or $p.IsFramework
        $item.IsProtected     = $isProt
        if     ($nonRemovable)  { $item.Risk = 'Marked non-removable by Windows'; $item.Plain = 'Windows itself refuses to remove this one.' }
        elseif ($p.IsFramework) { $item.Risk = 'Shared framework - other apps depend on it'; $item.Plain = 'Other apps need this to run. Removing it stops them working.' }
        elseif ($isProt)        { $item.Risk = 'Core Windows shell component'; $item.Plain = 'Part of the Windows desktop itself - the Start menu, search, the sign-in screen. Removing it can leave Windows unusable.' }
        elseif ($item.IsSystem) { $item.Risk = 'Inbox app - removable, may return after a feature update'; $item.Plain = 'An app Microsoft ships with Windows. Safe to remove, but a big Windows update may put it back.' }
        else                    { $item.Risk = 'Safe to remove'; $item.Plain = 'An app you installed from the Microsoft Store. Removing it only removes that app.' }
        $item.Safety = if ($isProt -or $nonRemovable) { 'Risky' } elseif ($item.IsSystem) { 'Careful' } else { 'Safe' }

        if ($seen.Add("appx|$($p.PackageFullName)")) { $out.Add($item) }
    }

    # ---- provisioned-only packages (staged for future users) --------------
    foreach ($dn in $prov.Keys) {
        if ($out | Where-Object { $_.RawName -eq $dn }) { continue }
        $item = New-Object WAM.AppItem
        $item.Name        = $dn
        $item.RawName     = $dn
        $item.Source      = 'Store (staged only)'
        $item.Scope       = 'New users'
        $item.Version     = ($prov[$dn] -split '_')[1]
        $item.IsSystem    = $true
        $item.IsProtected = $false
        $item.Risk        = 'Staged for new user profiles only'
        $item.Safety      = 'Safe'
        $item.Plain       = 'Not installed for you - it is only waiting to be installed for any NEW user account on this PC.'
        $item.PackageFullName = $prov[$dn]
        if ($seen.Add("prov|$dn")) { $out.Add($item) }
    }

    if ($IncludeCli) {
        # names already known from the registry, so winget/choco do not duplicate them
        $known = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
        foreach ($a in $out) { if ($a.Name) { [void]$known.Add($a.Name) } }
        try {
            foreach ($c in (WAM-Get-CliApps -Known $known)) {
                if ($seen.Add("cli|$($c.Manager)|$($c.Source)|$($c.RawName)")) { $out.Add($c) }
            }
        } catch { }   # a broken package manager must not cost us the whole app list
    }

    if ($IncludeFeatures) {
        WAM-P $Prog 0 0 'Asking DISM for Windows features and capabilities (slow)...'
        try {
            foreach ($f in (WAM-Get-Features)) { if ($seen.Add("feat|$($f.Source)|$($f.RawName)")) { $out.Add($f) } }
        } catch { }   # DISM failing must not cost us the whole app list
    }

    WAM-P $Prog 0 0 'Sorting results...'

    ,($out | Sort-Object Name)
}

# ---------------------------------------------------------------------------
#  WINGET UPGRADES  (locale-independent fixed-width table parser)
# ---------------------------------------------------------------------------
function WAM-Get-Upgrades {
    $out = New-Object System.Collections.Generic.List[object]
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { return ,$out }

    $prev = $null
    try { $prev = [Console]::OutputEncoding; [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
    $raw = & winget.exe upgrade --include-unknown --accept-source-agreements 2>$null | Out-String
    try { if ($prev) { [Console]::OutputEncoding = $prev } } catch { }

    $lines = $raw -split "`r?`n"
    $sep = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^-{10,}') { $sep = $i; break } }
    if ($sep -lt 1) { return ,$out }

    $header = $lines[$sep - 1]
    $cols = @()
    foreach ($m in [regex]::Matches($header, '(?<=^|\s{2})\S')) { $cols += $m.Index }
    if ($cols.Count -lt 4) { return ,$out }

    for ($i = $sep + 1; $i -lt $lines.Count; $i++) {
        $l = $lines[$i]
        if (-not $l -or $l.Trim() -eq '') { continue }
        if ($l -match '^\s*\d+\s+(upgrade|package)') { break }
        if ($l -match 'require explicit targeting|^\s*-+\s*$') { break }
        if ($l.Length -lt ($cols[3] + 1)) { continue }

        $f = @()
        for ($c = 0; $c -lt $cols.Count; $c++) {
            $start = $cols[$c]
            $end   = if ($c -lt $cols.Count - 1) { [math]::Min($cols[$c + 1], $l.Length) } else { $l.Length }
            if ($start -ge $l.Length) { $f += '' } else { $f += $l.Substring($start, $end - $start).Trim() }
        }
        if (-not $f[0] -or -not $f[1]) { continue }

        $u = New-Object WAM.UpdateItem
        $u.Selected  = $true
        $u.Name      = $f[0]
        $u.Id        = $f[1]
        $u.Current   = $f[2]
        $u.Available = $f[3]
        $u.Source    = if ($f.Count -gt 4) { $f[4] } else { 'winget' }
        $out.Add($u)
    }
    ,$out
}

function WAM-Invoke-Upgrade {
    param([string]$Id)
    $wargs = @('upgrade','--id',$Id,'--exact','--silent','--include-unknown',
              '--accept-package-agreements','--accept-source-agreements',
              '--disable-interactivity','--force')
    $o = & winget.exe @wargs 2>&1 | Out-String
    [pscustomobject]@{ Id = $Id; ExitCode = $LASTEXITCODE; Output = $o.Trim() }
}

function WAM-Scan-StoreUpdates {
    try {
        $ns = 'Root\cimv2\mdm\dmmap'
        $cl = 'MDM_EnterpriseModernAppManagement_AppManagement01'
        Get-CimInstance -Namespace $ns -ClassName $cl -ErrorAction Stop |
            Invoke-CimMethod -MethodName UpdateScanMethod -ErrorAction Stop | Out-Null
        'Store update scan triggered. Updates install in the background via the Microsoft Store.'
    } catch {
        "Could not trigger a Store scan: $($_.Exception.Message)"
    }
}
'@

$script:Lib2 = @'
# ---------------------------------------------------------------------------
#  UNINSTALL  (nothing is blocked - the UI asks twice for risky items)
# ---------------------------------------------------------------------------
function WAM-Split-Uninstall {
    param([string]$Cmd)
    $Cmd = $Cmd.Trim()
    if ($Cmd.StartsWith('"')) {
        $end = $Cmd.IndexOf('"', 1)
        if ($end -gt 0) { return @{ Exe = $Cmd.Substring(1, $end - 1); Args = $Cmd.Substring($end + 1).Trim() } }
    }
    $m = [regex]::Match($Cmd, '^(.*?\.exe)\s*(.*)$', 'IgnoreCase')
    if ($m.Success) { return @{ Exe = $m.Groups[1].Value.Trim(); Args = $m.Groups[2].Value.Trim() } }
    return @{ Exe = $Cmd; Args = '' }
}

function WAM-Uninstall-App {
    param($App, [bool]$Quiet = $true)
    $r = [pscustomobject]@{ Name = $App.Name; Status = 'Failed'; Detail = '' }
    try {
        if ($App.Manager) {
            switch ($App.Manager) {
                'winget'   { $o = & winget.exe uninstall --id $App.RawName --exact --silent --accept-source-agreements 2>&1 | Out-String
                             $r.Status = if ($LASTEXITCODE -eq 0) { 'Removed' } else { 'Check' }; $r.Detail = "winget exit $LASTEXITCODE"; return $r }
                'choco'    { $o = & choco.exe uninstall $App.RawName -y --remove-dependencies 2>&1 | Out-String
                             $r.Status = if ($LASTEXITCODE -in 0,1605) { 'Removed' } else { 'Check' }; $r.Detail = "choco exit $LASTEXITCODE"; return $r }
                'scoop'    {
                    if (-not (Get-Command scoop.cmd -EA SilentlyContinue) -and -not (Get-Command scoop -EA SilentlyContinue)) { $r.Detail = 'scoop is not on this PC.'; return $r }
                    $o = WAM-Run 'cmd.exe' @('/c','scoop','uninstall',$App.RawName) 180
                    $r.Status = if ($o.Ok) { 'Removed' } else { 'Check' }
                    $r.Detail = "scoop exit $($o.Code): $(WAM-LastLine $o)"; return $r
                }
                'npm'      {
                    if (-not (Get-Command npm.cmd -EA SilentlyContinue)) { $r.Detail = 'npm is not on this PC.'; return $r }
                    $o = WAM-Run 'cmd.exe' @('/c','npm','uninstall','-g',$App.RawName) 240
                    $r.Status = if ($o.Ok) { 'Removed' } else { 'Check' }
                    $r.Detail = "npm exit $($o.Code): $(WAM-LastLine $o)"; return $r
                }
                'pip'      {
                    if (-not (Get-Command pip.exe -EA SilentlyContinue) -and -not (Get-Command pip3.exe -EA SilentlyContinue)) { $r.Detail = 'pip is not on this PC.'; return $r }
                    $o = WAM-Run 'cmd.exe' @('/c','pip','uninstall','-y',$App.RawName) 240
                    $r.Status = if ($o.Ok -and $o.Out -match '(?i)successfully uninstalled') { 'Removed' } elseif ($o.Ok) { 'Check' } else { 'Failed' }
                    $r.Detail = "pip exit $($o.Code): $(WAM-LastLine $o)"; return $r
                }
                'pipx'     {
                    if (-not (Get-Command pipx.exe -EA SilentlyContinue)) { $r.Detail = 'pipx is not on this PC.'; return $r }
                    $o = WAM-Run 'cmd.exe' @('/c','pipx','uninstall',$App.RawName) 240
                    $r.Status = if ($o.Ok) { 'Removed' } else { 'Check' }
                    $r.Detail = "pipx exit $($o.Code): $(WAM-LastLine $o)"; return $r
                }
                'dotnet'   {
                    if (-not (Get-Command dotnet.exe -EA SilentlyContinue)) { $r.Detail = 'dotnet is not on this PC.'; return $r }
                    $o = WAM-Run 'dotnet.exe' @('tool','uninstall','--global',$App.RawName) 180
                    $r.Status = if ($o.Ok) { 'Removed' } else { 'Failed' }
                    $r.Detail = "dotnet exit $($o.Code): $(WAM-LastLine $o)"; return $r
                }
                'cargo'    {
                    if (-not (Get-Command cargo.exe -EA SilentlyContinue)) { $r.Detail = 'cargo is not on this PC.'; return $r }
                    $o = WAM-Run 'cargo.exe' @('uninstall',$App.RawName) 240
                    $r.Status = if ($o.Ok) { 'Removed' } else { 'Failed' }
                    $r.Detail = "cargo exit $($o.Code): $(WAM-LastLine $o)"; return $r
                }
                'wsl'      {
                    if (-not (Get-Command wsl.exe -EA SilentlyContinue)) { $r.Detail = 'wsl is not on this PC.'; return $r }
                    $o = WAM-Run 'wsl.exe' @('--unregister',$App.RawName) 240
                    $r.Status = if ($o.Ok) { 'Removed' } else { 'Failed' }
                    $r.Detail = if ($o.Ok) { 'Distribution unregistered - its Linux filesystem is gone.' } else { "wsl exit $($o.Code): $(WAM-LastLine $o)" }
                    return $r
                }
                'psmodule' {
                    $done = $false
                    try { Uninstall-Module -Name $App.RawName -AllVersions -Force -ErrorAction Stop; $done = $true } catch { }
                    if (-not $done -and $App.InstallLocation -and (Test-Path -LiteralPath $App.InstallLocation)) {
                        Remove-Item -LiteralPath $App.InstallLocation -Recurse -Force -ErrorAction Stop; $done = $true
                        $r.Detail = 'Module folder deleted (it was not registered with PowerShellGet).'
                    }
                    $r.Status = if ($done) { 'Removed' } else { 'Failed' }
                    if (-not $done) { $r.Detail = 'Module not found on disk.' }
                    return $r
                }
                'file'     {
                    if (-not $App.InstallLocation -or -not (Test-Path -LiteralPath $App.InstallLocation)) { $r.Detail = 'File already gone.'; $r.Status = 'Skipped'; return $r }
                    Remove-Item -LiteralPath $App.InstallLocation -Force -ErrorAction Stop
                    $r.Status = 'Removed'; $r.Detail = "Deleted $($App.InstallLocation)"; return $r
                }
            }
        }
        if ($App.Source -eq 'Windows feature') {
            if ($App.Version -ne 'Enabled') { $r.Status = 'Skipped'; $r.Detail = 'Feature is not enabled.'; return $r }
            Disable-WindowsOptionalFeature -Online -FeatureName $App.RawName -NoRestart -ErrorAction Stop | Out-Null
            $r.Status = 'Removed'; $r.Detail = 'Feature turned off - a restart may be needed.'
            return $r
        }
        if ($App.Source -eq 'Windows capability') {
            Remove-WindowsCapability -Online -Name $App.RawName -ErrorAction Stop | Out-Null
            $r.Status = 'Removed'; $r.Detail = 'Capability removed.'
            return $r
        }
        if ($App.Source -like 'Store*') {
            $removed = $false
            if ($App.PackageFullName -and $App.Source -ne 'Store (staged only)') {
                if (WAM-Test-Admin) { Remove-AppxPackage -Package $App.PackageFullName -AllUsers -ErrorAction Stop }
                else                { Remove-AppxPackage -Package $App.PackageFullName -ErrorAction Stop }
                $removed = $true
            }
            $p = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
                 Where-Object { $_.DisplayName -eq $App.RawName }
            if ($p) {
                Remove-AppxProvisionedPackage -Online -PackageName $p.PackageName -ErrorAction SilentlyContinue | Out-Null
                $removed = $true
                $r.Detail = 'Also de-provisioned (will not come back for new users).'
            }
            if ($removed) { $r.Status = 'Removed' } else { $r.Detail = 'Nothing to remove.' }
            return $r
        }

        $cmd = if ($Quiet -and $App.QuietUninstall) { $App.QuietUninstall } else { $App.UninstallString }
        if (-not $cmd) { $r.Detail = 'No uninstall command registered. Try Settings > Apps, or remove the folder from the Cleanup tab.'; return $r }

        if ($cmd -match '(?i)msiexec') {
            $g = [regex]::Match($cmd, '\{[0-9A-Fa-f\-]{36}\}')
            if ($g.Success) {
                $a = "/x $($g.Value) /qn /norestart REBOOT=ReallySuppress"
                $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList $a -Wait -PassThru -ErrorAction Stop
                $r.Status = if ($p.ExitCode -in 0,1605,1614,3010) { 'Removed' } else { 'Failed' }
                $r.Detail = "msiexec exit $($p.ExitCode)"
                return $r
            }
        }

        $s = WAM-Split-Uninstall $cmd
        $a = $s.Args
        # Only add a silent switch when the uninstaller is one we recognise. Guessing a
        # switch for an unknown uninstaller makes it fail on a bad argument, so those are
        # run interactively instead - the user just clicks through the vendor's own window.
        if ($Quiet -and -not $App.QuietUninstall -and $a -notmatch '(?i)(/S\b|/silent|/quiet|--silent|/VERYSILENT)') {
            if     ($s.Exe -match '(?i)unins\d*\.exe')                 { $a = ($a + ' /VERYSILENT /SUPPRESSMSGBOXES /NORESTART').Trim() }  # Inno Setup
            elseif ($s.Exe -match '(?i)(uninstall|uninst|uninstaller)\.exe') { $a = ($a + ' /S').Trim() }                                    # NSIS
            elseif ($s.Exe -match '(?i)\\(setup|installer)\.exe')      { $a = ($a + ' --uninstall --silent').Trim() }                      # Chromium-style
        }
        if (-not (Test-Path -LiteralPath $s.Exe)) { $r.Detail = "Uninstaller missing: $($s.Exe). Use the Cleanup tab to remove leftovers."; return $r }
        $p = if ($a) { Start-Process -FilePath $s.Exe -ArgumentList $a -Wait -PassThru -ErrorAction Stop }
             else    { Start-Process -FilePath $s.Exe -Wait -PassThru -ErrorAction Stop }
        $r.Status = if ($p.ExitCode -in 0,1605,1614,3010) { 'Removed' } else { 'Check' }
        $r.Detail = "exit $($p.ExitCode)"
    } catch {
        $r.Detail = $_.Exception.Message
    }
    $r
}

# ---------------------------------------------------------------------------
#  STARTUP + SERVICES + SCHEDULED TASKS
# ---------------------------------------------------------------------------
function WAM-Get-Startup {
    $out = New-Object System.Collections.Generic.List[object]

    $runKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
    )
    foreach ($k in $runKeys) {
        if (-not (Test-Path $k)) { continue }
        $p = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
        foreach ($prop in $p.PSObject.Properties) {
            if ($prop.Name -like 'PS*') { continue }
            $s = New-Object WAM.StartupItem
            $s.Kind      = 'Startup (registry)'
            $s.Name      = $prop.Name
            $s.Command   = [string]$prop.Value
            $s.Location  = $k
            $s.RegPath   = $k
            $s.ValueName = $prop.Name
            $s.State     = 'Enabled'
            $s.StartMode = 'Logon'
            $s.IsProtected = ($prop.Name -match '(?i)(SecurityHealth|WindowsDefender|OneDriveSetup|RTHDVCPL)')
            $s.Advice    = if ($prop.Name -match '(?i)(SecurityHealth|WindowsDefender)') { 'Security - leave this one on' }
                           elseif ($prop.Name -match '(?i)(update|updater|helper|assistant|tray|agent|sync)') { 'Usually fine to stop' }
                           else { 'Have a look at what it is first' }
            $s.Safety    = if ($s.IsProtected) { 'Risky' } elseif ($prop.Name -match '(?i)(update|updater|helper|assistant|tray|agent|sync)') { 'Safe' } else { 'Careful' }
            $s.Plain     = 'A program that launches itself every time you sign in. Stopping it does not uninstall anything - you can still open the program yourself.'
            $out.Add($s)
        }
    }

    $folders = @(
        @{ P = [Environment]::GetFolderPath('Startup');       L = 'Startup folder (this user)' },
        @{ P = [Environment]::GetFolderPath('CommonStartup'); L = 'Startup folder (all users)' }
    )
    foreach ($f in $folders) {
        if (-not $f.P -or -not (Test-Path $f.P)) { continue }
        foreach ($file in (Get-ChildItem -Path $f.P -File -ErrorAction SilentlyContinue)) {
            $s = New-Object WAM.StartupItem
            $s.Kind = 'Startup (shortcut)'; $s.Name = $file.BaseName; $s.Command = $file.FullName
            $s.Location = $f.L; $s.FilePath = $file.FullName; $s.State = 'Enabled'; $s.StartMode = 'Logon'
            $s.Advice = 'Usually fine to stop'
            $s.Safety = 'Safe'
            $s.Plain  = 'A shortcut in your Startup folder. Stopping it just moves the shortcut into the backup folder - the program itself stays installed.'
            $out.Add($s)
        }
    }

    foreach ($svc in (Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)) {
        $s = New-Object WAM.StartupItem
        $s.Kind        = 'Service'
        $s.Name        = "$($svc.DisplayName)"
        $s.ServiceName = $svc.Name
        $s.State       = $svc.State
        $s.StartMode   = $svc.StartMode
        $s.Command     = $svc.PathName
        $s.Location    = 'services.msc'
        $s.IsProtected = ($WAMProtectedSvc -contains $svc.Name)
        $s.Risk        = "Service '$($svc.Name)' - $($svc.StartMode) start, currently $($svc.State)"
        $s.Safety      = if ($WAMProtectedSvc -contains $svc.Name) { 'Risky' }
                         elseif ($svc.PathName -match '(?i)\\(Program Files|ProgramData)\\') { 'Safe' } else { 'Careful' }
        $s.Plain       = 'A background service. Windows and your apps use these for things that run without a window. Stopping the wrong one can break sound, networking or sign-in.'
        $s.Advice      = if ($WAMProtectedSvc -contains $svc.Name) { 'DO NOT STOP - Windows may not start' }
                         elseif ($svc.StartMode -eq 'Disabled') { 'Already off' }
                         elseif ($svc.PathName -match '(?i)\\(Program Files|Program Files \(x86\)|ProgramData)\\') { 'Belongs to an app you installed - usually fine to stop' }
                         else { 'Part of Windows - check what it does first' }
        $out.Add($s)
    }

    foreach ($t in (Get-ScheduledTask -ErrorAction SilentlyContinue)) {
        $trig = $t.Triggers | ForEach-Object { $_.CimClass.CimClassName }
        if (-not ($trig -match 'Logon|Boot|Startup')) { continue }
        $s = New-Object WAM.StartupItem
        $s.Kind      = 'Scheduled task'
        $s.Name      = $t.TaskName
        $s.State     = [string]$t.State
        $s.StartMode = ($trig -join ',') -replace 'MSFT_Task|Trigger',''
        $s.Command   = ($t.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' ; '
        $s.Location  = $t.TaskPath
        $s.TaskPath  = $t.TaskPath
        $s.IsProtected = ($t.TaskPath -like '\Microsoft\Windows\*')
        $s.Advice    = if ($t.TaskPath -like '\Microsoft\Windows\*') { 'Windows housekeeping - leave it' } else { 'Belongs to an app - fine to stop' }
        $s.Safety    = if ($t.TaskPath -like '\Microsoft\Windows\*') { 'Careful' } else { 'Safe' }
        $s.Plain     = 'A job Windows runs on a schedule or when you sign in - usually an updater or a housekeeping chore.'
        $out.Add($s)
    }

    ,($out | Sort-Object Kind, Name)
}

function WAM-Toggle-Startup {
    param($Item, [string]$Mode, [string]$BackupDir)
    try {
        switch ($Item.Kind) {
            'Service' {
                if ($Mode -eq 'Disable') {
                    Stop-Service -Name $Item.ServiceName -Force -ErrorAction SilentlyContinue
                    Set-Service  -Name $Item.ServiceName -StartupType Disabled -ErrorAction Stop
                    return "Disabled service $($Item.ServiceName)"
                } else {
                    Set-Service  -Name $Item.ServiceName -StartupType Automatic -ErrorAction Stop
                    Start-Service -Name $Item.ServiceName -ErrorAction SilentlyContinue
                    return "Enabled service $($Item.ServiceName)"
                }
            }
            'Scheduled task' {
                if ($Mode -eq 'Disable') { Disable-ScheduledTask -TaskName $Item.Name -TaskPath $Item.TaskPath -ErrorAction Stop | Out-Null; return "Disabled task $($Item.Name)" }
                else                     { Enable-ScheduledTask  -TaskName $Item.Name -TaskPath $Item.TaskPath -ErrorAction Stop | Out-Null; return "Enabled task $($Item.Name)" }
            }
            'Startup (registry)' {
                if ($Mode -ne 'Disable') { return 'Re-enable from the .reg backup in AppManager-Data\Backups' }
                $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
                $safe  = ($Item.Name -replace '[^\w\.-]','_')
                $file  = Join-Path $BackupDir "startup_$safe`_$stamp.reg"
                $hive  = $Item.RegPath -replace '^HKLM:','HKEY_LOCAL_MACHINE' -replace '^HKCU:','HKEY_CURRENT_USER'
                $val   = (Get-ItemProperty -Path $Item.RegPath -Name $Item.ValueName).$($Item.ValueName)
                $esc   = ([string]$val) -replace '\\','\\\\' -replace '"','\"'
                @("Windows Registry Editor Version 5.00","","[$hive]","`"$($Item.ValueName)`"=`"$esc`"") |
                    Set-Content -Path $file -Encoding ASCII
                Remove-ItemProperty -Path $Item.RegPath -Name $Item.ValueName -ErrorAction Stop
                return "Removed startup entry. Backup: $file"
            }
            'Startup (shortcut)' {
                if ($Mode -ne 'Disable') { return 'Restore the shortcut from AppManager-Data\Backups' }
                $dest = Join-Path $BackupDir (Split-Path $Item.FilePath -Leaf)
                Move-Item -LiteralPath $Item.FilePath -Destination $dest -Force -ErrorAction Stop
                return "Moved shortcut to $dest"
            }
        }
    } catch { return "FAILED: $($_.Exception.Message)" }
}
'@

$script:Lib3 = @'
# ---------------------------------------------------------------------------
#  SYSTEM HEALTH / OS REPORT
# ---------------------------------------------------------------------------
function WAM-Get-Health {
    $sb = New-Object Text.StringBuilder
    function hAdd($t) { [void]$sb.AppendLine($t) }

    $os  = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    if (-not $os) { return "Windows Management Instrumentation did not answer.`r`nRun 'winmgmt /verifyrepository' from an elevated prompt - the WMI repository may need repairing." }
    $cs  = Get-CimInstance Win32_ComputerSystem  -ErrorAction SilentlyContinue
    $cpu = Get-CimInstance Win32_Processor       -ErrorAction SilentlyContinue | Select-Object -First 1
    $bios= Get-CimInstance Win32_BIOS            -ErrorAction SilentlyContinue
    $cv  = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue

    hAdd '=============================================================='
    hAdd ' OPERATING SYSTEM'
    hAdd '=============================================================='
    hAdd ("  Edition          : {0}" -f $os.Caption)
    hAdd ("  Feature update   : {0}" -f $cv.DisplayVersion)
    hAdd ("  Build            : {0}.{1}" -f $cv.CurrentBuild, $cv.UBR)
    hAdd ("  Architecture     : {0}" -f $os.OSArchitecture)
    hAdd ("  Installed on     : {0:yyyy-MM-dd}" -f $os.InstallDate)
    hAdd ("  Last boot        : {0:yyyy-MM-dd HH:mm}" -f $os.LastBootUpTime)
    $up = (Get-Date) - $os.LastBootUpTime
    hAdd ("  Uptime           : {0}d {1}h {2}m" -f $up.Days, $up.Hours, $up.Minutes)
    hAdd ("  Locale / TZ      : {0} / {1}" -f (Get-Culture).Name, (Get-TimeZone -ErrorAction SilentlyContinue).Id)
    hAdd ''
    hAdd '=============================================================='
    hAdd ' HARDWARE'
    hAdd '=============================================================='
    hAdd ("  Machine          : {0} {1}" -f $cs.Manufacturer, $cs.Model)
    hAdd ("  Serial / BIOS    : {0} / {1} ({2})" -f $bios.SerialNumber, $bios.SMBIOSBIOSVersion, $bios.ReleaseDate)
    hAdd ("  CPU              : {0} ({1} cores / {2} threads)" -f $cpu.Name, $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors)
    $ramGB  = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    $freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
    $usedPct= if ($ramGB -gt 0) { [math]::Round(100 - ($freeGB / $ramGB * 100)) } else { 0 }
    hAdd ("  Memory           : {0} GB total, {1} GB free ({2}% in use)" -f $ramGB, $freeGB, $usedPct)
    foreach ($g in (Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)) {
        hAdd ("  GPU              : {0} (driver {1})" -f $g.Name, $g.DriverVersion)
    }
    hAdd ''
    hAdd '=============================================================='
    hAdd ' STORAGE'
    hAdd '=============================================================='
    foreach ($d in (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue)) {
        $tot = [math]::Round($d.Size / 1GB, 1); $fr = [math]::Round($d.FreeSpace / 1GB, 1)
        $pct = if ($tot) { [math]::Round(($tot - $fr) / $tot * 100) } else { 0 }
        $bar = ('#' * [math]::Round($pct / 4)).PadRight(25, '.')
        $flag= if ($pct -ge 90) { '  <-- CRITICALLY LOW' } elseif ($pct -ge 80) { '  <-- getting full' } else { '' }
        hAdd ("  {0} {1,-12} [{2}] {3,3}%  {4} GB free of {5} GB{6}" -f $d.DeviceID, $d.VolumeName, $bar, $pct, $fr, $tot, $flag)
    }
    foreach ($p in (Get-PhysicalDisk -ErrorAction SilentlyContinue)) {
        hAdd ("  Physical: {0,-32} {1,-8} health={2} " -f $p.FriendlyName, $p.MediaType, $p.HealthStatus)
    }
    hAdd ''
    hAdd '=============================================================='
    hAdd ' SECURITY'
    hAdd '=============================================================='
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        hAdd ("  Defender real-time : {0}" -f $mp.RealTimeProtectionEnabled)
        hAdd ("  Antivirus signature: {0} (updated {1:yyyy-MM-dd})" -f $mp.AntivirusSignatureVersion, $mp.AntivirusSignatureLastUpdated)
        hAdd ("  Last quick scan    : {0}" -f $mp.QuickScanEndTime)
        hAdd ("  Tamper protection  : {0}" -f $mp.IsTamperProtected)
    } catch { add '  Defender status unavailable (third-party AV, or access denied).' }
    try {
        $fw = Get-NetFirewallProfile -ErrorAction Stop
        hAdd ("  Firewall           : " + (($fw | ForEach-Object { "$($_.Name)=$($_.Enabled)" }) -join '  '))
    } catch { }
    try {
        foreach ($b in (Get-BitLockerVolume -ErrorAction Stop)) {
            hAdd ("  BitLocker {0,-3}      : {1} ({2}%)" -f $b.MountPoint, $b.ProtectionStatus, $b.EncryptionPercentage)
        }
    } catch { }
    hAdd ''
    hAdd '=============================================================='
    hAdd ' UPDATES AND PENDING WORK'
    hAdd '=============================================================='
    $pending = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $pending += 'Component servicing' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $pending += 'Windows Update' }
    $pfro = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue
    if ($pfro) { $pending += 'Pending file renames' }
    hAdd ("  Reboot pending     : {0}" -f $(if ($pending) { 'YES - ' + ($pending -join ', ') } else { 'No' }))
    $hf = Get-HotFix -ErrorAction SilentlyContinue | Sort-Object InstalledOn -Descending | Select-Object -First 5
    foreach ($h in $hf) { add ("  {0,-12} {1,-10} {2:yyyy-MM-dd}" -f $h.HotFixID, $h.Description, $h.InstalledOn) }
    hAdd ''
    hAdd '=============================================================='
    hAdd ' RECENT SYSTEM ERRORS (last 24h)'
    hAdd '=============================================================='
    $ev = Get-WinEvent -FilterHashtable @{ LogName='System'; Level=1,2; StartTime=(Get-Date).AddDays(-1) } -MaxEvents 12 -ErrorAction SilentlyContinue
    if ($ev) { foreach ($e in $ev) { add ("  {0:MM-dd HH:mm} [{1}] {2}" -f $e.TimeCreated, $e.ProviderName, (($e.Message -split "`n")[0])) } }
    else     { add '  No critical or error events in the last 24 hours.' }
    hAdd ''
    hAdd "  Full log: $($env:TEMP)  |  Report generated $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
    $sb.ToString()
}

function WAM-Get-BigFiles {
    param([string]$Root = 'C:\', [int]$Top = 40)
    $out = New-Object System.Collections.Generic.List[object]
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        foreach ($f in [IO.Directory]::EnumerateFiles($Root, '*', [IO.SearchOption]::AllDirectories)) {
            try {
                $fi = New-Object IO.FileInfo $f
                if ($fi.Name -match '(?i)^(pagefile|hiberfil|swapfile)\.sys$') { continue }
                if ($fi.Length -gt 100MB) {
                    $c = New-Object WAM.CleanupItem
                    $c.Category  = 'Large file'
                    $c.Name      = $fi.Name
                    $c.Path      = $fi.FullName
                    $c.SizeMB    = [math]::Round($fi.Length / 1MB, 1)
                    $c.LastWrite = $fi.LastWriteTime.ToString('yyyy-MM-dd')
                    $c.Reason    = if ($fi.FullName -like "$env:SystemRoot\*") { 'Over 100 MB - inside the Windows folder, be careful' } else { 'Over 100 MB' }
                    $c.Action    = 'Delete file permanently'
                    $c.Safety    = 'Careful'
                    $c.Plain     = 'A large file. This one is DELETED for good, not moved to the recycle bin - make sure you know what it is.'
                    $out.Add($c)
                }
            } catch { }
            if ($sw.Elapsed.TotalSeconds -gt 90) { break }
        }
    } catch { }
    ,($out | Sort-Object SizeMB -Descending | Select-Object -First $Top)
}

# ---------------------------------------------------------------------------
#  CLEANUP: junk + leftovers from uninstalled apps
# ---------------------------------------------------------------------------
function WAM-Get-Cleanup {
    param($Apps)
    $out = New-Object System.Collections.Generic.List[object]

    $junk = @(
        @{ P = $env:TEMP;                                            N = 'User temp files';        R = 'Safe - recreated on demand' },
        @{ P = "$env:SystemRoot\Temp";                               N = 'Windows temp files';     R = 'Safe - recreated on demand' },
        @{ P = "$env:SystemRoot\SoftwareDistribution\Download";      N = 'Windows Update cache';   R = 'Safe - re-downloaded if needed' },
        @{ P = "$env:SystemRoot\Prefetch";                           N = 'Prefetch data';          R = 'Safe - rebuilt over a few boots' },
        @{ P = "$env:LOCALAPPDATA\Microsoft\Windows\INetCache";      N = 'Internet cache';         R = 'Safe' },
        @{ P = "$env:LOCALAPPDATA\Microsoft\Windows\Explorer";       N = 'Thumbnail / icon cache'; R = 'Safe - rebuilt automatically' },
        @{ P = "$env:LOCALAPPDATA\CrashDumps";                       N = 'Crash dumps';            R = 'Safe unless debugging' },
        @{ P = "$env:ProgramData\Microsoft\Windows\WER";             N = 'Error reporting queue';  R = 'Safe' },
        @{ P = "$env:LOCALAPPDATA\Temp";                             N = 'Local temp';             R = 'Safe' },
        @{ P = "$env:SystemRoot\Logs\CBS";                           N = 'Servicing logs';         R = 'Safe - keep if troubleshooting' },
        @{ P = "$env:SystemRoot\Downloaded Program Files";           N = 'Legacy ActiveX cache';   R = 'Safe' }
    )
    foreach ($j in $junk) {
        if (-not $j.P -or -not (Test-Path -LiteralPath $j.P)) { continue }
        $sz = WAM-FolderSize $j.P 5
        if ($sz -lt 1) { continue }
        $c = New-Object WAM.CleanupItem
        $c.Category = 'Junk / cache'; $c.Name = $j.N; $c.Path = $j.P; $c.SizeMB = $sz
        $c.Reason = $j.R; $c.Action = 'Empty folder contents'
        $c.Safety = 'Safe'
        $c.Plain = 'Temporary files. Windows makes these again whenever it needs them - clearing them never touches your own documents.'
        $c.LastWrite = (Get-Item -LiteralPath $j.P).LastWriteTime.ToString('yyyy-MM-dd')
        $c.Selected = $true
        $out.Add($c)
    }

    try {
        $rb = 0
        foreach ($d in (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3')) {
            $p = Join-Path $d.DeviceID '$Recycle.Bin'
            if (Test-Path -LiteralPath $p) { $rb += (WAM-FolderSize $p 5) }
        }
        if ($rb -gt 1) {
            $c = New-Object WAM.CleanupItem
            $c.Category='Junk / cache'; $c.Name='Recycle Bin'; $c.Path='shell:RecycleBinFolder'
            $c.SizeMB=$rb; $c.Reason='Deleted items - unrecoverable once emptied'; $c.Action='Empty Recycle Bin'; $c.Safety='Careful'
            $c.Plain='Everything you have deleted but not yet emptied. Once emptied it is gone for good.'
            $out.Add($c)
        }
    } catch { }

    # ---- leftovers: folders that no installed app claims -------------------
    $stop = @('inc','ltd','llc','corp','the','and','com','gmbh','limited','corporation','company',
              'software','technologies','technology','systems','group','holdings','international',
              'win32','x64','x86','win','app','apps','edition','version','setup','install','installer')

    $known = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    # NOTE: New-Object HashSet[string] ($array) splats the array as constructor arguments and
    # fails, leaving $null behind - which would make every single folder look orphaned. Both
    # of these are built by hand on purpose.
    $tokenSet = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    $normList = New-Object System.Collections.Generic.List[string]

    foreach ($a in $Apps) {
        if ($a.InstallLocation) { [void]$known.Add(($a.InstallLocation.TrimEnd('\'))) }
        foreach ($t in @($a.Name, $a.Publisher, $a.RawName)) {
            if (-not $t) { continue }
            foreach ($w in ($t -split '[^A-Za-z0-9]+')) {
                $lw = $w.ToLower()
                if ($lw.Length -ge 3 -and $stop -notcontains $lw) { [void]$tokenSet.Add($lw) }
            }
            $n = ($t -replace '[^A-Za-z0-9]','').ToLower()
            if ($n.Length -ge 3) { $normList.Add($n) }
        }
    }

    $skip = @('WindowsApps','Common Files','Microsoft','Windows Defender','WindowsPowerShell','PowerShell',
              'Internet Explorer','Windows NT','ModifiableWindowsApps','Packages','Temp','Microsoft Office',
              'dotnet','Windows Photo Viewer','Windows Mail','Windows Media Player','Uninstall Information',
              'Application Data','History','INetCache','Comms','ConnectedDevicesPlatform','D3DSCache',
              'PlaceholderTileLogoFolder','Publishers','VirtualStore','Package Cache','SystemAppData')

    $roots = @(
        @{ P = $env:ProgramFiles;            L = 'Program Files' },
        @{ P = ${env:ProgramFiles(x86)};     L = 'Program Files (x86)' },
        @{ P = $env:ProgramData;             L = 'ProgramData' },
        @{ P = $env:LOCALAPPDATA;            L = 'AppData\Local' },
        @{ P = $env:APPDATA;                 L = 'AppData\Roaming' }
    )
    $ri = 0
    foreach ($r in $roots) {
        $ri++
        if ($tokenSet.Count -lt 5 -or $normList.Count -lt 5) { break }   # inventory looks wrong - flag nothing
        if (-not $r.P -or -not (Test-Path -LiteralPath $r.P)) { continue }
        $dirs = @(Get-ChildItem -LiteralPath $r.P -Directory -ErrorAction SilentlyContinue)
        $di = 0
        foreach ($dir in $dirs) {
            $di++
            if (($di % 5) -eq 0) { WAM-P $Prog $di $dirs.Count "Checking $($r.L) for folders no installed app claims" }
            if ($skip -contains $dir.Name) { continue }
            if ($known.Contains($dir.FullName.TrimEnd('\'))) { continue }
            # a folder is "claimed" if any word in its name is an app/publisher word, or if its
            # squashed name appears inside one (catches 7-Zip, VLC, Notepad++ and friends)
            $hit = $false
            foreach ($w in ($dir.Name -split '[^A-Za-z0-9]+')) {
                if ($w.Length -ge 3 -and $tokenSet.Contains($w.ToLower())) { $hit = $true; break }
            }
            if (-not $hit) {
                $dn = ($dir.Name -replace '[^A-Za-z0-9]','').ToLower()
                if ($dn.Length -ge 3) {
                    foreach ($nm in $normList) {
                        if ($nm.Contains($dn) -or ($dn.Length -ge 4 -and $dn.Contains($nm))) { $hit = $true; break }
                    }
                }
            }
            if ($hit) { continue }
            $age = ((Get-Date) - $dir.LastWriteTime).Days
            $sz  = WAM-FolderSize $dir.FullName 3
            if ($age -lt 14 -and $sz -lt 5) { continue }
            if ($sz -lt 1 -and $age -lt 120)  { continue }
            $c = New-Object WAM.CleanupItem
            $c.Category  = "Leftover ($($r.L))"
            $c.Name      = $dir.Name
            $c.Path      = $dir.FullName
            $c.SizeMB    = $sz
            $c.LastWrite = $dir.LastWriteTime.ToString('yyyy-MM-dd')
            $c.Reason    = "No installed app claims this folder; untouched for $age days"
            $c.Action    = 'Quarantine (reversible)'
            $c.Safety    = 'Safe'
            $c.Plain     = 'A folder left behind by a program that is no longer installed. It is MOVED to the quarantine folder, not deleted - if anything breaks you can move it straight back.'
            $out.Add($c)
        }
    }

    # ---- orphaned uninstall entries ---------------------------------------
    foreach ($a in $Apps) {
        if ($a.Source -ne 'Desktop' -or -not $a.RegKey) { continue }
        $loc = $a.InstallLocation
        if ($loc -and -not (Test-Path -LiteralPath $loc)) {
            $c = New-Object WAM.CleanupItem
            $c.Category='Orphaned registry entry'; $c.Name=$a.Name; $c.Path=$a.RegKey; $c.SizeMB=0
            $c.Reason="Listed in Apps & Features but its folder is gone ($loc)"
            $c.Action='Delete registry key'; $c.LastWrite=''
            $c.Safety='Careful'
            $c.Plain='A ghost entry in the Windows apps list, pointing at a program that is already gone. Removing it tidies the list, and it is exported to a backup file first.'
            $out.Add($c)
        }
    }

    $seenP = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    foreach ($x in $out) { if ($x.Path) { [void]$seenP.Add($x.Path) } }

    WAM-P $Prog 0 0 'Deep scan: caches, dumps, logs and browser data...'
    foreach ($x in (WAM-Get-DeepJunk)) { if ($x -and $seenP.Add($x.Path)) { $out.Add($x) } }

    WAM-P $Prog 0 0 'Deep scan: shortcuts, services and tasks pointing at missing files...'
    foreach ($x in (WAM-Get-Orphans -Apps $Apps)) { if ($x -and $seenP.Add($x.Path)) { $out.Add($x) } }

    WAM-P $Prog 0 0 'Sorting findings...'
    ,($out | Sort-Object Category, @{ E = 'SizeMB'; Descending = $true })
}

function WAM-Do-Cleanup {
    param($Item, [string]$QuarantineDir)
    try {
        switch -Wildcard ($Item.Action) {
            'Empty folder*' {
                $n = 0
                Get-ChildItem -LiteralPath $Item.Path -Force -ErrorAction SilentlyContinue | ForEach-Object {
                    try { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop; $n++ } catch { }
                }
                return "Cleared $n items from $($Item.Name)"
            }
            'Empty Recycle*' {
                Clear-RecycleBin -Force -ErrorAction Stop
                return 'Recycle Bin emptied'
            }
            'Quarantine*' {
                $dest = Join-Path $QuarantineDir ("{0}__{1}" -f $Item.Name, (Get-Date -Format 'yyyyMMdd-HHmmss'))
                Move-Item -LiteralPath $Item.Path -Destination $dest -Force -ErrorAction Stop
                return "Moved to quarantine: $dest"
            }
            'Delete service*' {
                $exp = Join-Path $QuarantineDir ("service_{0}_{1}.reg" -f ($Item.Path -replace '[^\w]','_'), (Get-Date -Format 'yyyyMMdd-HHmmss'))
                & reg.exe export "HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\$($Item.Path)" $exp /y | Out-Null
                Stop-Service -Name $Item.Path -Force -ErrorAction SilentlyContinue
                $o = & sc.exe delete $Item.Path 2>&1 | Out-String
                return "Service '$($Item.Path)' deleted (backup: $exp). $($o.Trim())"
            }
            'Delete scheduled task*' {
                $leaf = Split-Path $Item.Path -Leaf
                $folder = Split-Path $Item.Path -Parent
                if (-not $folder.EndsWith('\')) { $folder = $folder + '\' }
                Unregister-ScheduledTask -TaskName $leaf -TaskPath $folder -Confirm:$false -ErrorAction Stop
                return "Scheduled task '$leaf' removed"
            }
            'Delete file*' {
                Remove-Item -LiteralPath $Item.Path -Force -ErrorAction Stop
                return "Deleted $($Item.Path)"
            }
            'Delete registry*' {
                $exp = Join-Path $QuarantineDir ("reg_{0}_{1}.reg" -f ($Item.Name -replace '[^\w]','_'), (Get-Date -Format 'yyyyMMdd-HHmmss'))
                $native = $Item.Path -replace '^Microsoft\.PowerShell\.Core\\Registry::',''
                & reg.exe export $native $exp /y | Out-Null
                Remove-Item -LiteralPath $Item.Path -Recurse -Force -ErrorAction Stop
                return "Registry key removed (backup: $exp)"
            }
            default { return 'No action defined - reviewed only' }
        }
    } catch { return "FAILED: $($_.Exception.Message)" }
}

function WAM-New-RestorePoint {
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
        Checkpoint-Computer -Description "Windows 11 App Manager" -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        'Restore point created.'
    } catch {
        "Could not create a restore point: $($_.Exception.Message)`r`n(System Protection may be turned off, or one was created in the last 24 hours.)"
    }
}
'@

# ============================================================================
#  LIB 4 - TERMINAL / COMMAND-LINE PACKAGE MANAGERS
#  winget, Chocolatey, Scoop, npm, pip, dotnet tools, PowerShell modules,
#  Cargo, Go, WSL distributions and loose executables on PATH.
# ============================================================================
$script:Lib4 = @'
# Run a console tool with a hard timeout and capture its output. Async read plus
# WaitForExit avoids the classic redirect deadlock on chatty tools like npm.
function WAM-Run {
    param([string]$File, [string[]]$CmdArgs, [int]$TimeoutSec = 30)
    $res = [pscustomobject]@{ Out = ''; Err = ''; Code = -1; Ok = $false; Note = '' }
    try {
        $quoted = foreach ($a in $CmdArgs) { if ($a -match '\s') { '"' + $a + '"' } else { $a } }
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName               = $File
        $psi.Arguments              = ($quoted -join ' ')
        $psi.UseShellExecute        = $false
        $psi.CreateNoWindow         = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError  = $true
        try { $psi.StandardOutputEncoding = [Text.Encoding]::UTF8 } catch { }
        $p = [Diagnostics.Process]::Start($psi)
        $task = $p.StandardOutput.ReadToEndAsync()
        $etask = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutSec * 1000)) {
            try { $p.Kill() } catch { }
            $res.Note = "timed out after $TimeoutSec seconds"
            return $res
        }
        $res.Out  = $task.Result
        $res.Err  = $etask.Result
        $res.Code = $p.ExitCode
        $res.Ok   = ($p.ExitCode -eq 0)
    } catch {
        $res.Note = $_.Exception.Message
    }
    $res
}

# Last non-empty line of a tool's output - what to show the user as the result.
function WAM-LastLine {
    param($RunResult)
    $t = ($RunResult.Out + "`n" + $RunResult.Err) -split "`r?`n" | Where-Object { $_.Trim() }
    if ($t) { ($t | Select-Object -Last 1).Trim() } else { $RunResult.Note }
}

# Generic parser for the fixed-width "Name  Id  Version" tables winget and
# dotnet print. Column offsets come from the header, so it survives translation.
function WAM-Parse-Table {
    param([string]$Raw)
    $rows = New-Object System.Collections.Generic.List[object]
    if (-not $Raw) { return ,$rows }
    $lines = $Raw -split "`r?`n"
    $sep = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^\s*-{5,}') { $sep = $i; break } }
    if ($sep -lt 1) { return ,$rows }
    $header = $lines[$sep - 1]
    $cols = @()
    foreach ($m in [regex]::Matches($header, '(?<=^|\s{2})\S')) { $cols += $m.Index }
    if ($cols.Count -lt 2) { return ,$rows }
    for ($i = $sep + 1; $i -lt $lines.Count; $i++) {
        $l = $lines[$i]
        if (-not $l -or $l.Trim() -eq '') { continue }
        if ($l -match '^\s*\d+\s+\S+\s+(available|installed)') { continue }
        $f = @()
        for ($c = 0; $c -lt $cols.Count; $c++) {
            $st = $cols[$c]
            $en = if ($c -lt $cols.Count - 1) { [math]::Min($cols[$c + 1], $l.Length) } else { $l.Length }
            if ($st -ge $l.Length) { $f += '' } else { $f += $l.Substring($st, $en - $st).Trim() }
        }
        if ($f[0]) { $rows.Add($f) }
    }
    ,$rows
}

function WAM-CliItem {
    param([string]$Name, [string]$Version, [string]$Source, [string]$Manager,
          [string]$Publisher = '', [string]$Loc = '', [string]$Cmd = '',
          [string]$Risk = 'Command-line tool - removing it only affects your terminal',
          [double]$SizeMB = 0, [string]$Extra = '')
    $i = New-Object WAM.AppItem
    $i.Name            = $Name
    $i.RawName         = $Name
    $i.Version         = $Version
    $i.Source          = $Source
    $i.Manager         = $Manager
    $i.Publisher       = $Publisher
    $i.Scope           = 'User'
    $i.InstallLocation = $Loc
    $i.UninstallString = $Cmd
    $i.Risk            = $Risk
    $i.SizeMB          = $SizeMB
    $i.Extra           = $Extra
    $i.Safety          = if ($Manager -eq 'wsl') { 'Risky' } elseif ($Manager -in 'file','pip') { 'Careful' } else { 'Safe' }
    $i.Plain           = switch ($Manager) {
        'wsl'      { 'A whole Linux system installed inside Windows. Removing it deletes every file inside it - there is no recycle bin for this.' }
        'file'     { 'A single program file sitting in a folder on your PATH. Check what it is before deleting it.' }
        'pip'      { 'A Python add-on. Other Python programs may need it.' }
        'npm'      { 'A command-line tool installed with npm. Only affects the terminal.' }
        'psmodule' { 'A PowerShell add-on. Only affects PowerShell.' }
        default    { 'A tool installed from a command line. Removing it only affects the terminal.' }
    }
    $i
}

# Join-Path throws when the base is null, which on a stripped environment would kill
# the whole sweep. This returns an empty string instead.
function WAM-SafeJoin {
    param([string]$Base, [string]$Child)
    if (-not $Base) { return '' }
    try { Join-Path $Base $Child } catch { '' }
}

function WAM-Get-CliApps {
    param($Known)
    $out = New-Object System.Collections.Generic.List[object]
    $home1 = if ($env:USERPROFILE) { $env:USERPROFILE } elseif ($env:HOME) { $env:HOME } else { '' }
    if (-not $Known) { $Known = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase) }
    $step = 0; $steps = 11

    # ---- 1. winget -------------------------------------------------------
    $step++; WAM-P $Prog $step $steps 'Command-line tools: asking winget what is installed'
    try {
        if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
            foreach ($r in (WAM-Parse-Table (WAM-Run 'winget.exe' @('list','--accept-source-agreements') 40).Out)) {
                $nm = $r[0]; $id = if ($r.Count -gt 1) { $r[1] } else { '' }
                if (-not $id -or $id -eq '') { continue }
                if ($Known.Contains($nm)) { continue }
                if ($id -notmatch '\.' -and $id -notmatch '_') { continue }
                $it = WAM-CliItem -Name $nm -Version $(if ($r.Count -gt 2) { $r[2] } else { '' }) `
                                  -Source 'winget' -Manager 'winget' -Publisher ($id -split '\.')[0] `
                                  -Cmd "winget uninstall --id $id --exact --silent" `
                                  -Risk 'Tracked by winget - uninstalls cleanly'
                $it.RawName = $id; $it.WingetId = $id
                $out.Add($it)
            }
        }

    } catch { }
    # ---- 2. Chocolatey ---------------------------------------------------
    $step++; WAM-P $Prog $step $steps 'Command-line tools: Chocolatey'
    try {
        if (Get-Command choco.exe -ErrorAction SilentlyContinue) {
            $raw = (WAM-Run 'choco.exe' @('list','--limit-output') 30).Out
            if (-not ($raw -match '\|')) { $raw = (WAM-Run 'choco.exe' @('list','--local-only','--limit-output') 30).Out }
            foreach ($l in ($raw -split "`r?`n")) {
                if ($l -notmatch '^([^|]+)\|(.+)$') { continue }
                $nm = $Matches[1].Trim(); $ver = $Matches[2].Trim()
                if (-not $nm -or $nm -eq 'chocolatey') { continue }
                if ($Known.Contains($nm)) { continue }
                $out.Add((WAM-CliItem -Name $nm -Version $ver -Source 'Chocolatey' -Manager 'choco' `
                          -Publisher 'Chocolatey' -Cmd "choco uninstall $nm -y" `
                          -Loc "$env:ChocolateyInstall\lib\$nm"))
            }
        }

    } catch { }
    # ---- 3. Scoop --------------------------------------------------------
    $step++; WAM-P $Prog $step $steps 'Command-line tools: Scoop'
    try {
        $scoopRoot = if ($env:SCOOP) { $env:SCOOP } else { WAM-SafeJoin $home1 'scoop' }
        if ($scoopRoot -and (Test-Path (WAM-SafeJoin $scoopRoot 'apps'))) {
            foreach ($d in (Get-ChildItem (WAM-SafeJoin $scoopRoot 'apps') -Directory -ErrorAction SilentlyContinue)) {
                if ($d.Name -eq 'scoop') { continue }
                $ver = ''
                $cur = Join-Path $d.FullName 'current'
                if (Test-Path $cur) {
                    try { $ver = (Get-Content (Join-Path $cur 'manifest.json') -Raw -ErrorAction Stop | ConvertFrom-Json).version } catch { }
                }
                if (-not $ver) { $ver = (Get-ChildItem $d.FullName -Directory | Where-Object { $_.Name -ne 'current' } | Select-Object -Last 1).Name }
                $out.Add((WAM-CliItem -Name $d.Name -Version $ver -Source 'Scoop' -Manager 'scoop' `
                          -Publisher 'Scoop' -Loc $d.FullName -Cmd "scoop uninstall $($d.Name)" `
                          -SizeMB (WAM-FolderSize $d.FullName 2)))
            }
        }

    } catch { }
    # ---- 4. npm global ---------------------------------------------------
    $step++; WAM-P $Prog $step $steps 'Command-line tools: npm global packages'
    try {
        if (Get-Command npm.cmd -ErrorAction SilentlyContinue) {
            $j = (WAM-Run 'cmd.exe' @('/c','npm','ls','-g','--depth=0','--json') 45).Out
            try {
                $o = $j | ConvertFrom-Json
                if ($o.dependencies) {
                    foreach ($d in $o.dependencies.PSObject.Properties) {
                        if ($d.Name -eq 'npm') { continue }
                        $out.Add((WAM-CliItem -Name $d.Name -Version ([string]$d.Value.version) -Source 'npm global' `
                                  -Manager 'npm' -Publisher 'npm registry' -Cmd "npm uninstall -g $($d.Name)"))
                    }
                }
            } catch { }
        }

    } catch { }
    # ---- 5. pip ----------------------------------------------------------
    $step++; WAM-P $Prog $step $steps 'Command-line tools: Python pip packages'
    try {
        $pipExe = $null
        foreach ($cand in 'pip.exe','pip3.exe') { if (Get-Command $cand -ErrorAction SilentlyContinue) { $pipExe = $cand; break } }
        if ($pipExe) {
            $j = (WAM-Run 'cmd.exe' @('/c',$pipExe,'list','--format=json','--disable-pip-version-check') 45).Out
            try {
                foreach ($d in ($j | ConvertFrom-Json)) {
                    if ($d.name -in 'pip','setuptools','wheel') { continue }
                    $out.Add((WAM-CliItem -Name $d.name -Version $d.version -Source 'Python (pip)' -Manager 'pip' `
                              -Publisher 'PyPI' -Cmd "pip uninstall -y $($d.name)" `
                              -Risk 'Python package - other packages may depend on it'))
                }
            } catch { }
        }

    } catch { }
    # ---- 5b. pipx ---------------------------------------------------------
    if (Get-Command pipx.exe -ErrorAction SilentlyContinue) {
        try {
            $j = (WAM-Run 'cmd.exe' @('/c','pipx','list','--json') 45).Out
            $o = $j | ConvertFrom-Json
            foreach ($v in $o.venvs.PSObject.Properties) {
                $meta = $v.Value.metadata.main_package
                $out.Add((WAM-CliItem -Name $v.Name -Version ([string]$meta.package_version) -Source 'pipx' -Manager 'pipx' `
                          -Publisher 'PyPI (pipx)' -Cmd "pipx uninstall $($v.Name)" `
                          -Risk 'Isolated Python app - removing it affects nothing else'))
            }
        } catch { }
    }

    # ---- 6. dotnet global tools -----------------------------------------
    $step++; WAM-P $Prog $step $steps 'Command-line tools: .NET global tools'
    try {
        if (Get-Command dotnet.exe -ErrorAction SilentlyContinue) {
            foreach ($r in (WAM-Parse-Table (WAM-Run 'dotnet.exe' @('tool','list','--global') 30).Out)) {
                if (-not $r[0]) { continue }
                $out.Add((WAM-CliItem -Name $r[0] -Version $(if ($r.Count -gt 1) { $r[1] } else { '' }) `
                          -Source '.NET tool' -Manager 'dotnet' -Publisher 'NuGet' `
                          -Cmd "dotnet tool uninstall --global $($r[0])" `
                          -Extra $(if ($r.Count -gt 2) { "command: $($r[2])" } else { '' })))
            }
        }

    } catch { }
    # ---- 7. PowerShell modules (user-installed only) ---------------------
    $step++; WAM-P $Prog $step $steps 'Command-line tools: PowerShell modules'
    try {
        $modRoots = @(
            (WAM-SafeJoin $home1 'Documents\WindowsPowerShell\Modules'),
            (WAM-SafeJoin $home1 'Documents\PowerShell\Modules'),
            (WAM-SafeJoin $env:ProgramFiles 'WindowsPowerShell\Modules'),
            (WAM-SafeJoin $env:ProgramFiles 'PowerShell\Modules')
        )
        foreach ($mr in $modRoots) {
            if (-not (Test-Path $mr)) { continue }
            foreach ($d in (Get-ChildItem $mr -Directory -ErrorAction SilentlyContinue)) {
                $ver = (Get-ChildItem $d.FullName -Directory -ErrorAction SilentlyContinue |
                        Sort-Object Name -Descending | Select-Object -First 1).Name
                $out.Add((WAM-CliItem -Name $d.Name -Version $ver -Source 'PowerShell module' -Manager 'psmodule' `
                          -Publisher 'PowerShell Gallery' -Loc $d.FullName `
                          -Cmd "Uninstall-Module -Name $($d.Name) -AllVersions -Force" `
                          -SizeMB (WAM-FolderSize $d.FullName 2)))
            }
        }

    } catch { }
    # ---- 8. Cargo (Rust) -------------------------------------------------
    $step++; WAM-P $Prog $step $steps 'Command-line tools: Rust / Cargo'
    try {
        $cargoBin = WAM-SafeJoin $home1 '.cargo\bin'
        if ($cargoBin -and (Test-Path $cargoBin)) {
            foreach ($f in (Get-ChildItem $cargoBin -Filter *.exe -ErrorAction SilentlyContinue)) {
                if ($f.BaseName -in 'cargo','rustc','rustup','rustdoc','rust-gdb','rust-lldb','cargo-clippy','cargo-fmt','clippy-driver','rustfmt') { continue }
                $out.Add((WAM-CliItem -Name $f.BaseName -Version '' -Source 'Cargo (Rust)' -Manager 'cargo' `
                          -Publisher 'crates.io' -Loc $f.FullName -Cmd "cargo uninstall $($f.BaseName)" `
                          -SizeMB ([math]::Round($f.Length / 1MB, 1))))
            }
        }

    } catch { }
    # ---- 9. Go binaries --------------------------------------------------
    $step++; WAM-P $Prog $step $steps 'Command-line tools: Go binaries'
    try {
        $goBin = if ($env:GOBIN) { $env:GOBIN } else { WAM-SafeJoin $home1 'go\bin' }
        if ($goBin -and (Test-Path $goBin)) {
            foreach ($f in (Get-ChildItem $goBin -Filter *.exe -ErrorAction SilentlyContinue)) {
                $out.Add((WAM-CliItem -Name $f.BaseName -Version '' -Source 'Go binary' -Manager 'file' `
                          -Publisher 'go install' -Loc $f.FullName -Cmd "Delete $($f.FullName)" `
                          -SizeMB ([math]::Round($f.Length / 1MB, 1))))
            }
        }

    } catch { }
    # ---- 10. WSL distributions ------------------------------------------
    $step++; WAM-P $Prog $step $steps 'Command-line tools: WSL distributions'
    try {
        if (Get-Command wsl.exe -ErrorAction SilentlyContinue) {
            $prevEnc = $null
            try { $prevEnc = [Console]::OutputEncoding; [Console]::OutputEncoding = [Text.Encoding]::Unicode } catch { }
            $raw = ''
            try { $raw = (& wsl.exe --list --quiet 2>$null | Out-String) } catch { }
            try { if ($prevEnc) { [Console]::OutputEncoding = $prevEnc } } catch { }
            foreach ($l in ($raw -split "`r?`n")) {
                $d = ($l -replace "`0", '').Trim()
                if (-not $d) { continue }
                $sz = 0.0
                    $wd = WAM-CliItem -Name $d -Version 'WSL' -Source 'WSL distribution' -Manager 'wsl' `
                          -Publisher 'Windows Subsystem for Linux' -Cmd "wsl --unregister $d" `
                          -Risk 'DESTRUCTIVE - unregistering deletes the whole Linux filesystem and everything inside it' `
                          -SizeMB $sz
                $wd.IsProtected = $true
                $out.Add($wd)
            }
        }

    } catch { }
    # ---- 11. loose executables on PATH ----------------------------------
    $step++; WAM-P $Prog $step $steps 'Command-line tools: executables on your PATH'
    try {
        $skipRoots = @($env:SystemRoot, (Join-Path $env:ProgramFiles 'dotnet'), $scoopRoot, $cargoBin, $goBin) |
                     Where-Object { $_ }
        $count = 0
        foreach ($dir in (($env:PATH -split ';') | Select-Object -Unique)) {
            if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
            $full = try { (Resolve-Path -LiteralPath $dir).Path } catch { $dir }
            $skip = $false
            foreach ($sr in $skipRoots) { if ($full -like "$sr*") { $skip = $true; break } }
            if ($skip) { continue }
            foreach ($f in (Get-ChildItem -LiteralPath $full -File -ErrorAction SilentlyContinue |
                            Where-Object { $_.Extension -in '.exe','.cmd','.bat','.ps1' })) {
                if ($count -ge 400) { break }
                $count++
                $out.Add((WAM-CliItem -Name $f.Name -Version '' -Source 'PATH executable' -Manager 'file' `
                          -Publisher (Split-Path $full -Leaf) -Loc $f.FullName -Cmd "Delete $($f.FullName)" `
                          -Risk 'Loose tool on your PATH - check what it is before deleting' `
                          -SizeMB ([math]::Round($f.Length / 1MB, 1)) -Extra "folder: $full"))
            }
        }

    } catch { }
    WAM-P $Prog $steps $steps 'Command-line tools: done'
    ,$out
}
'@

# ============================================================================
#  LIB 5 - DEEP JUNK AND ORPHAN DETECTION
#  Everything that is cache, everything that belongs to software that is no
#  longer installed, and everything pointing at a file that no longer exists.
# ============================================================================
$script:Lib5 = @'
function WAM-Junk-Row {
    param([string]$Cat, [string]$Name, [string]$Path, [string]$Reason,
          [string]$Action = 'Empty folder contents', [bool]$Pick = $true, [int]$Budget = 4)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    $sz = WAM-FolderSize $Path $Budget
    if ($sz -lt 1) { return $null }
    $c = New-Object WAM.CleanupItem
    $c.Category = $Cat; $c.Name = $Name; $c.Path = $Path; $c.SizeMB = $sz
    $c.Reason = $Reason; $c.Action = $Action; $c.Selected = $Pick
    $c.Safety = if ($Action -like 'Quarantine*' -or $Action -like 'Empty*') { 'Safe' } else { 'Careful' }
    $c.Plain  = 'A cache. Programs rebuild these on their own - clearing them frees space and never touches your files.'
    try { $c.LastWrite = (Get-Item -LiteralPath $Path -Force).LastWriteTime.ToString('yyyy-MM-dd') } catch { }
    $c
}

# Every cache, staging area and dump Windows and common apps leave behind.
function WAM-Get-DeepJunk {
    $out = New-Object System.Collections.Generic.List[object]
    $lp  = $env:LOCALAPPDATA
    $ap  = $env:APPDATA
    $pd  = $env:ProgramData
    $wr  = $env:SystemRoot
    $sd  = $env:SystemDrive

    $spots = @(
        @{ C='Windows cache';  N='Delivery Optimization cache';   P="$wr\SoftwareDistribution\DeliveryOptimization"; R='Peer-to-peer update chunks - safe' }
        @{ C='Windows cache';  N='Windows Update download cache'; P="$wr\SoftwareDistribution\Download";            R='Safe - re-downloaded if needed' }
        @{ C='Windows cache';  N='Font cache';                    P="$wr\ServiceProfiles\LocalService\AppData\Local\FontCache"; R='Safe - rebuilt on next logon' }
        @{ C='Windows cache';  N='D3D shader cache';              P="$lp\D3DSCache";                                R='Safe - games rebuild it' }
        @{ C='Windows cache';  N='NVIDIA shader cache';           P="$lp\NVIDIA\DXCache";                           R='Safe - rebuilt while playing' }
        @{ C='Windows cache';  N='AMD shader cache';              P="$lp\AMD\DxCache";                              R='Safe - rebuilt while playing' }
        @{ C='Windows cache';  N='Windows installer patch cache'; P="$pd\Package Cache";                            R='Setup files kept for repair - removing them means repair/uninstall may ask for the installer'; K=$false }
        @{ C='Windows cache';  N='Legacy ActiveX cache';          P="$wr\Downloaded Program Files";                 R='Safe' }
        @{ C='Windows cache';  N='Windows upgrade staging';       P="$sd\`$WINDOWS.~BT";                            R='Leftover from a Windows upgrade - safe once the upgrade worked'; K=$false }
        @{ C='Windows cache';  N='Windows upgrade staging (WS)';  P="$sd\`$WINDOWS.~WS";                            R='Leftover from a Windows upgrade'; K=$false }
        @{ C='Windows cache';  N='Previous Windows installation'; P="$sd\Windows.old";                              R='Your old Windows - deleting it means you cannot roll back'; K=$false }
        @{ C='Crash data';     N='System memory dump';            P="$wr\MEMORY.DMP";                               R='Full crash dump - only useful for debugging a BSOD'; A='Delete file permanently'; K=$false }
        @{ C='Crash data';     N='Minidumps';                     P="$wr\Minidump";                                 R='Small crash dumps'; K=$false }
        @{ C='Crash data';     N='App crash dumps';               P="$lp\CrashDumps";                               R='Safe unless debugging' }
        @{ C='Crash data';     N='Error reporting queue';         P="$pd\Microsoft\Windows\WER\ReportQueue";        R='Safe' }
        @{ C='Crash data';     N='Error reporting archive';       P="$pd\Microsoft\Windows\WER\ReportArchive";      R='Safe' }
        @{ C='Crash data';     N='Error reporting (user)';        P="$lp\Microsoft\Windows\WER";                    R='Safe' }
        @{ C='Logs';           N='Servicing logs (CBS)';          P="$wr\Logs\CBS";                                 R='Safe - keep if you are troubleshooting updates' }
        @{ C='Logs';           N='Windows upgrade logs';          P="$wr\Panther";                                  R='Safe' }
        @{ C='Logs';           N='DISM logs';                     P="$wr\Logs\DISM";                                R='Safe' }
        @{ C='Logs';           N='Windows Update logs';           P="$wr\Logs\WindowsUpdate";                       R='Safe' }
        @{ C='Browser cache';  N='Edge cache';                    P="$lp\Microsoft\Edge\User Data\Default\Cache";   R='Safe - pages re-download' }
        @{ C='Browser cache';  N='Edge code cache';               P="$lp\Microsoft\Edge\User Data\Default\Code Cache"; R='Safe' }
        @{ C='Browser cache';  N='Chrome cache';                  P="$lp\Google\Chrome\User Data\Default\Cache";    R='Safe - pages re-download' }
        @{ C='Browser cache';  N='Chrome code cache';             P="$lp\Google\Chrome\User Data\Default\Code Cache"; R='Safe' }
        @{ C='Browser cache';  N='Brave cache';                   P="$lp\BraveSoftware\Brave-Browser\User Data\Default\Cache"; R='Safe' }
        @{ C='Browser cache';  N='Opera cache';                   P="$lp\Opera Software\Opera Stable\Cache";        R='Safe' }
        @{ C='Browser cache';  N='Vivaldi cache';                 P="$lp\Vivaldi\User Data\Default\Cache";          R='Safe' }
        @{ C='App cache';      N='Teams cache';                   P="$ap\Microsoft\Teams\Cache";                    R='Safe - Teams rebuilds it' }
        @{ C='App cache';      N='Discord cache';                 P="$ap\discord\Cache";                            R='Safe' }
        @{ C='App cache';      N='Spotify cache';                 P="$lp\Spotify\Storage";                          R='Cached audio - safe, re-streams' }
        @{ C='App cache';      N='Steam shader cache';            P="$pd\Steam\shadercache";                        R='Safe - Steam rebuilds it' }
        @{ C='App cache';      N='npm cache';                     P="$ap\npm-cache";                                R='Safe - npm re-downloads' }
        @{ C='App cache';      N='pip cache';                     P="$lp\pip\Cache";                                R='Safe - pip re-downloads' }
        @{ C='App cache';      N='NuGet package cache';           P="$env:USERPROFILE\.nuget\packages";             R='Safe but large - restores re-download'; K=$false }
        @{ C='App cache';      N='Yarn cache';                    P="$lp\Yarn\Cache";                               R='Safe' }
        @{ C='App cache';      N='Gradle cache';                  P="$env:USERPROFILE\.gradle\caches";              R='Safe - builds re-download'; K=$false }
        @{ C='App cache';      N='VS Code cached extensions';     P="$lp\Microsoft\vscode-cpptools";                R='Safe' }
        @{ C='App cache';      N='Adobe media cache';             P="$lp\Adobe\Common\Media Cache Files";           R='Safe - Adobe rebuilds it' }
        @{ C='Junk / cache';   N='Firefox cache';                 P="$lp\Mozilla\Firefox\Profiles";                 R='Cache inside Firefox profiles'; K=$false; B=6 }
    )

    $i = 0
    foreach ($sp in $spots) {
        $i++
        WAM-P $Prog $i $spots.Count "Measuring caches: $($sp.N)"
        $row = WAM-Junk-Row -Cat $sp.C -Name $sp.N -Path $sp.P -Reason $sp.R `
                            -Action $(if ($sp.ContainsKey('A')) { $sp.A } else { 'Empty folder contents' }) `
                            -Pick   $(if ($sp.ContainsKey('K')) { [bool]$sp.K } else { $true }) `
                            -Budget $(if ($sp.ContainsKey('B')) { [int]$sp.B } else { 4 })
        if ($row) { $out.Add($row) }
    }

    # temp folders of every user profile on the machine
    if (WAM-Test-Admin) {
        foreach ($u in (Get-ChildItem "$sd\Users" -Directory -ErrorAction SilentlyContinue)) {
            $t = Join-Path $u.FullName 'AppData\Local\Temp'
            $row = WAM-Junk-Row -Cat 'Junk / cache' -Name "Temp files ($($u.Name))" -Path $t `
                                -Reason 'Temporary files for this user account - safe' -Budget 3
            if ($row) { $out.Add($row) }
        }
    }

    # stale installers sitting in Downloads
    $dl = WAM-SafeJoin $env:USERPROFILE 'Downloads'
    if ($dl -and (Test-Path $dl)) {
        $old = @(Get-ChildItem $dl -File -ErrorAction SilentlyContinue |
                 Where-Object { $_.Extension -in '.msi','.exe','.iso','.zip' -and
                                $_.LastWriteTime -lt (Get-Date).AddDays(-90) -and $_.Length -gt 20MB })
        foreach ($f in $old) {
            $c = New-Object WAM.CleanupItem
            $c.Category='Old installers'; $c.Name=$f.Name; $c.Path=$f.FullName
            $c.SizeMB=[math]::Round($f.Length/1MB,1); $c.LastWrite=$f.LastWriteTime.ToString('yyyy-MM-dd')
            $c.Reason="Installer in Downloads, untouched for $(((Get-Date) - $f.LastWriteTime).Days) days"
            $c.Action='Delete file permanently'; $c.Selected=$false
            $c.Safety='Careful'
            $c.Plain='An installer you downloaded and have not touched in months. Deleting it is permanent - you would have to download it again.'
            $out.Add($c)
        }
    }
    ,$out
}

# Things that point at software which is no longer installed.
function WAM-Get-Orphans {
    param($Apps)
    $out = New-Object System.Collections.Generic.List[object]

    # --- 1. Start Menu and Desktop shortcuts whose target is gone ---------
    WAM-P $Prog 1 4 'Checking shortcuts for missing targets...'
    $sh = $null
    try { $sh = New-Object -ComObject WScript.Shell } catch { }
    if ($sh) {
        $lnkRoots = @(
            [Environment]::GetFolderPath('Programs'),
            [Environment]::GetFolderPath('CommonPrograms'),
            [Environment]::GetFolderPath('Desktop'),
            [Environment]::GetFolderPath('CommonDesktopDirectory')
        ) | Where-Object { $_ -and (Test-Path $_) }
        foreach ($lr in $lnkRoots) {
            foreach ($lnk in (Get-ChildItem -LiteralPath $lr -Filter *.lnk -Recurse -ErrorAction SilentlyContinue)) {
                $t = ''
                try { $t = $sh.CreateShortcut($lnk.FullName).TargetPath } catch { continue }
                if (-not $t) { continue }
                if ($t -match '^[A-Za-z]:\\' -and -not (Test-Path -LiteralPath $t)) {
                    $c = New-Object WAM.CleanupItem
                    $c.Category='Dead shortcut'; $c.Name=$lnk.BaseName; $c.Path=$lnk.FullName; $c.SizeMB=0
                    $c.LastWrite=$lnk.LastWriteTime.ToString('yyyy-MM-dd')
                    $c.Reason="Points at $t which no longer exists"
                    $c.Action='Quarantine (reversible)'; $c.Selected=$true
                    $c.Safety='Safe'
                    $c.Plain='A shortcut whose program has been uninstalled - clicking it just gives an error. It is moved to quarantine, not deleted.'
                    $out.Add($c)
                }
            }
        }
        try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) } catch { }
    }

    # --- 2. services whose binary is gone ---------------------------------
    WAM-P $Prog 2 4 'Checking services for missing binaries...'
    foreach ($svc in (Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)) {
        $pn = [string]$svc.PathName
        if (-not $pn) { continue }
        $exe = if ($pn.StartsWith('"')) { ($pn -split '"')[1] } else { ([regex]::Match($pn,'^(.*?\.exe)','IgnoreCase')).Groups[1].Value }
        if (-not $exe) { continue }
        $exe = [Environment]::ExpandEnvironmentVariables($exe)
        if (Test-Path -LiteralPath $exe) { continue }
        $c = New-Object WAM.CleanupItem
        $c.Category='Orphaned service'; $c.Name="$($svc.DisplayName) [$($svc.Name)]"; $c.Path=$svc.Name; $c.SizeMB=0
        $c.Reason="Service registered but its program is missing: $exe"
        $c.Action='Delete service'; $c.Selected=$false
        $c.Safety='Careful'
        $c.Plain='Windows still registers a background service whose program file has been deleted. Removing the registration is tidy-up, and it is backed up first.'
        $out.Add($c)
    }

    # --- 3. scheduled tasks whose program is gone -------------------------
    WAM-P $Prog 3 4 'Checking scheduled tasks for missing programs...'
    foreach ($t in (Get-ScheduledTask -ErrorAction SilentlyContinue)) {
        if ($t.TaskPath -like '\Microsoft\*') { continue }
        foreach ($a in $t.Actions) {
            $e = [string]$a.Execute
            if (-not $e) { continue }
            $e = [Environment]::ExpandEnvironmentVariables($e.Trim('"'))
            if ($e -notmatch '^[A-Za-z]:\\') { continue }
            if (Test-Path -LiteralPath $e) { continue }
            $c = New-Object WAM.CleanupItem
            $c.Category='Orphaned task'; $c.Name=$t.TaskName; $c.Path="$($t.TaskPath)$($t.TaskName)"; $c.SizeMB=0
            $c.Reason="Scheduled task runs $e which no longer exists"
            $c.Action='Delete scheduled task'; $c.Selected=$false
            $c.Safety='Careful'
            $c.Plain='A scheduled job pointing at a program that has been uninstalled. It fails silently every time it runs.'
            $out.Add($c)
            break
        }
    }

    # --- 4. empty folders left in AppData ---------------------------------
    WAM-P $Prog 4 4 'Looking for empty leftover folders...'
    foreach ($root in @($env:LOCALAPPDATA, $env:APPDATA)) {
        if (-not $root -or -not (Test-Path $root)) { continue }
        foreach ($d in (Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $has = $false
            try { $has = [IO.Directory]::EnumerateFileSystemEntries($d.FullName) | Select-Object -First 1 } catch { $has = $true }
            if ($has) { continue }
            $c = New-Object WAM.CleanupItem
            $c.Category='Empty folder'; $c.Name=$d.Name; $c.Path=$d.FullName; $c.SizeMB=0
            $c.LastWrite=$d.LastWriteTime.ToString('yyyy-MM-dd')
            $c.Reason='Completely empty - left behind by an uninstall'
            $c.Action='Quarantine (reversible)'; $c.Selected=$true
            $c.Safety='Safe'
            $c.Plain='An empty folder left behind by an uninstall. There is nothing inside it.'
            $out.Add($c)
        }
    }
    ,$out
}
'@

# ============================================================================
#  LIB 6 - DEEP HARDWARE INVENTORY
# ============================================================================
$script:Lib6 = @'
function WAM-Get-Hardware {
    $sb = New-Object Text.StringBuilder
    function w($t) { [void]$sb.AppendLine($t) }
    function hdr($t) { w ''; w ('=' * 78); w (" $t"); w ('=' * 78) }
    $step = 0; $steps = 12

    $step++; WAM-P $Prog $step $steps 'Hardware: system and motherboard'
    $cs   = Get-CimInstance Win32_ComputerSystem -EA SilentlyContinue
    if (-not $cs) { return "Windows Management Instrumentation did not answer.`r`nRun 'winmgmt /verifyrepository' from an elevated prompt - the WMI repository may need repairing." }
    $bb   = Get-CimInstance Win32_BaseBoard      -EA SilentlyContinue
    $bios = Get-CimInstance Win32_BIOS           -EA SilentlyContinue
    $enc  = Get-CimInstance Win32_SystemEnclosure -EA SilentlyContinue
    $chassisMap = @{ 3='Desktop';4='Low profile desktop';5='Pizza box';6='Mini tower';7='Tower';8='Portable';
                     9='Laptop';10='Notebook';11='Hand held';13='All in one';14='Sub notebook';
                     30='Tablet';31='Convertible';32='Detachable';35='Mini PC';36='Stick PC' }
    $ct = ''
    try { $ct = $chassisMap[[int]($enc.ChassisTypes[0])] } catch { }

    hdr 'SYSTEM'
    w ("  Manufacturer      : {0}" -f $cs.Manufacturer)
    w ("  Model             : {0}" -f $cs.Model)
    w ("  Form factor       : {0}" -f $(if ($ct) { $ct } else { 'unknown' }))
    w ("  Serial number     : {0}" -f $bios.SerialNumber)
    w ("  Domain / workgroup: {0}" -f $cs.Domain)
    w ("  Logged-on user    : {0}" -f $cs.UserName)

    hdr 'MOTHERBOARD AND FIRMWARE'
    w ("  Board             : {0} {1}" -f $bb.Manufacturer, $bb.Product)
    w ("  Board version     : {0}   serial {1}" -f $bb.Version, $bb.SerialNumber)
    w ("  BIOS / UEFI       : {0} {1}" -f $bios.Manufacturer, $bios.SMBIOSBIOSVersion)
    w ("  Firmware date     : {0:yyyy-MM-dd}" -f $bios.ReleaseDate)
    $fw = 'Legacy BIOS'
    try { if ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name PEFirmwareType -EA Stop).PEFirmwareType -eq 2) { $fw = 'UEFI' } } catch { }
    w ("  Firmware mode     : {0}" -f $fw)
    $sbt = 'unknown'
    try { $sbt = if (Confirm-SecureBootUEFI -EA Stop) { 'ON' } else { 'OFF' } } catch { $sbt = 'not supported / legacy boot' }
    w ("  Secure Boot       : {0}" -f $sbt)
    try {
        $tpm = Get-Tpm -EA Stop
        w ("  TPM               : present={0} ready={1} enabled={2} version={3}" -f $tpm.TpmPresent, $tpm.TpmReady, $tpm.TpmEnabled, $tpm.ManufacturerVersion)
    } catch {
        $t2 = Get-CimInstance -Namespace 'root\cimv2\security\microsofttpm' -ClassName Win32_Tpm -EA SilentlyContinue
        w ("  TPM               : {0}" -f $(if ($t2) { "spec $($t2.SpecVersion)" } else { 'not detected' }))
    }

    $step++; WAM-P $Prog $step $steps 'Hardware: processor'
    hdr 'PROCESSOR'
    foreach ($c in (Get-CimInstance Win32_Processor -EA SilentlyContinue)) {
        w ("  {0}" -f $c.Name)
        w ("    Socket          : {0}    architecture: {1}-bit" -f $c.SocketDesignation, $c.AddressWidth)
        w ("    Cores / threads : {0} cores, {1} logical processors" -f $c.NumberOfCores, $c.NumberOfLogicalProcessors)
        w ("    Base / max clock: {0} MHz / {1} MHz   (right now {2} MHz)" -f $c.CurrentClockSpeed, $c.MaxClockSpeed, $c.CurrentClockSpeed)
        w ("    Cache           : L2 {0} KB, L3 {1} KB" -f $c.L2CacheSize, $c.L3CacheSize)
        w ("    Virtualisation  : firmware enabled = {0}" -f $c.VirtualizationFirmwareEnabled)
        w ("    Load right now  : {0}%" -f $c.LoadPercentage)
    }
    try {
        $hv = (Get-CimInstance Win32_ComputerSystem).HypervisorPresent
        w ("  Hypervisor active : {0}" -f $hv)
    } catch { }

    $step++; WAM-P $Prog $step $steps 'Hardware: memory modules'
    hdr 'MEMORY'
    $ff = @{ 8='DIMM'; 12='SODIMM'; 0='Unknown'; 9='DIMM'; 13='SODIMM' }
    $mt = @{ 20='DDR'; 21='DDR2'; 24='DDR3'; 26='DDR4'; 34='DDR5'; 0='Unknown' }
    $tot = 0
    $mods = @(Get-CimInstance Win32_PhysicalMemory -EA SilentlyContinue)
    $arr  = Get-CimInstance Win32_PhysicalMemoryArray -EA SilentlyContinue | Select-Object -First 1
    w ("  Installed         : {0} GB across {1} module(s)" -f [math]::Round(($mods | Measure-Object Capacity -Sum).Sum / 1GB, 1), $mods.Count)
    if ($arr) { w ("  Slots             : {0} of {1} in use   max supported {2} GB" -f $mods.Count, $arr.MemoryDevices, [math]::Round($arr.MaxCapacityEx / 1MB / 1024, 0)) }
    w ''
    w ("  {0,-14} {1,-8} {2,-10} {3,-10} {4,-18} {5}" -f 'Slot','Size','Speed','Type','Manufacturer','Part number')
    w ("  {0}" -f ('-' * 74))
    foreach ($m in $mods) {
        $tot += $m.Capacity
        w ("  {0,-14} {1,-8} {2,-10} {3,-10} {4,-18} {5}" -f
            $m.DeviceLocator,
            ("$([math]::Round($m.Capacity/1GB,0)) GB"),
            ("$($m.ConfiguredClockSpeed) MHz"),
            $(if ($mt.ContainsKey([int]$m.SMBIOSMemoryType)) { $mt[[int]$m.SMBIOSMemoryType] } else { "type $($m.SMBIOSMemoryType)" }),
            ($m.Manufacturer -replace '\s+$',''),
            $m.PartNumber)
    }
    $os = Get-CimInstance Win32_OperatingSystem -EA SilentlyContinue
    w ''
    if ($os -and $os.TotalVisibleMemorySize -gt 0) {
        w ("  In use now        : {0} GB of {1} GB ({2}%)" -f
            [math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory)/1MB,1),
            [math]::Round($os.TotalVisibleMemorySize/1MB,1),
            [math]::Round(100 - ($os.FreePhysicalMemory / $os.TotalVisibleMemorySize * 100)))
    }

    $step++; WAM-P $Prog $step $steps 'Hardware: graphics and displays'
    hdr 'GRAPHICS AND DISPLAYS'
    foreach ($g in (Get-CimInstance Win32_VideoController -EA SilentlyContinue)) {
        w ("  {0}" -f $g.Name)
        $vram = if ($g.AdapterRAM -gt 0) { "$([math]::Round($g.AdapterRAM/1GB,1)) GB" } else { 'reported by driver' }
        w ("    Video memory    : {0}" -f $vram)
        w ("    Driver          : {0}   dated {1:yyyy-MM-dd}" -f $g.DriverVersion, $g.DriverDate)
        w ("    Current mode    : {0} x {1} @ {2} Hz, {3}-bit colour" -f $g.CurrentHorizontalResolution, $g.CurrentVerticalResolution, $g.CurrentRefreshRate, $g.CurrentBitsPerPixel)
        w ("    Status          : {0}" -f $g.Status)
    }
    try {
        foreach ($mon in (Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID -EA Stop)) {
            $dec = { param($a) if ($a) { (($a | Where-Object { $_ -gt 0 }) | ForEach-Object { [char]$_ }) -join '' } else { '' } }
            w ("  Monitor           : {0} {1} (made {2}, serial {3})" -f (& $dec $mon.ManufacturerName), (& $dec $mon.UserFriendlyName), $mon.YearOfManufacture, (& $dec $mon.SerialNumberID))
        }
    } catch { }

    $step++; WAM-P $Prog $step $steps 'Hardware: storage and SMART health'
    hdr 'STORAGE'
    try {
        foreach ($d in (Get-PhysicalDisk -EA Stop)) {
            w ("  {0}" -f $d.FriendlyName)
            w ("    Size / bus      : {0} GB   {1}   {2}" -f [math]::Round($d.Size/1GB,0), $d.BusType, $d.MediaType)
            w ("    Health          : {0}   operational: {1}" -f $d.HealthStatus, ($d.OperationalStatus -join ','))
            if ($d.PSObject.Properties['SerialNumber']) { w ("    Serial          : {0}" -f ($d.SerialNumber -replace '\s','')) }
            try {
                $rc = $d | Get-StorageReliabilityCounter -EA Stop
                $bits = @()
                if ($rc.Temperature)        { $bits += "temperature $($rc.Temperature) C" }
                if ($rc.PowerOnHours)       { $bits += "powered on $($rc.PowerOnHours) h (~$([math]::Round($rc.PowerOnHours/24/365,1)) years)" }
                if ($rc.Wear -ne $null)     { $bits += "wear $($rc.Wear)%" }
                if ($rc.ReadErrorsTotal)    { $bits += "read errors $($rc.ReadErrorsTotal)" }
                if ($rc.WriteErrorsTotal)   { $bits += "write errors $($rc.WriteErrorsTotal)" }
                if ($bits) { w ("    SMART           : {0}" -f ($bits -join ', ')) }
            } catch { }
        }
    } catch {
        foreach ($d in (Get-CimInstance Win32_DiskDrive -EA SilentlyContinue)) {
            w ("  {0}  ({1} GB, {2})  status {3}" -f $d.Model, [math]::Round($d.Size/1GB,0), $d.InterfaceType, $d.Status)
        }
    }
    w ''
    foreach ($v in (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -EA SilentlyContinue)) {
        $t = [math]::Round($v.Size/1GB,1); $f = [math]::Round($v.FreeSpace/1GB,1)
        $pct = if ($t) { [math]::Round(($t-$f)/$t*100) } else { 0 }
        $bar = ('#' * [math]::Round($pct/4)).PadRight(25,'.')
        w ("  {0} {1,-14} {2,-6} [{3}] {4,3}%   {5} GB free of {6} GB" -f $v.DeviceID, $v.VolumeName, $v.FileSystem, $bar, $pct, $f, $t)
    }

    $step++; WAM-P $Prog $step $steps 'Hardware: network adapters'
    hdr 'NETWORK'
    try {
        foreach ($a in (Get-NetAdapter -EA Stop | Sort-Object Status, Name)) {
            w ("  {0,-34} {1,-10} {2}" -f $a.Name, $a.Status, $a.LinkSpeed)
            w ("    Adapter         : {0}" -f $a.InterfaceDescription)
            w ("    MAC             : {0}" -f $a.MacAddress)
            try {
                $ip = Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -EA Stop | Select-Object -First 1
                if ($ip) { w ("    IPv4            : {0}/{1}" -f $ip.IPAddress, $ip.PrefixLength) }
                $dns = (Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -EA Stop).ServerAddresses
                if ($dns) { w ("    DNS             : {0}" -f ($dns -join ', ')) }
            } catch { }
        }
    } catch {
        foreach ($a in (Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -EA SilentlyContinue)) {
            w ("  {0}  {1}  {2}" -f $a.Description, $a.MACAddress, ($a.IPAddress -join ', '))
        }
    }

    $step++; WAM-P $Prog $step $steps 'Hardware: battery and power'
    hdr 'POWER'
    $bat = @(Get-CimInstance Win32_Battery -EA SilentlyContinue)
    if ($bat) {
        foreach ($b in $bat) {
            w ("  Battery           : {0} ({1})" -f $b.Name, $b.DeviceID)
            w ("    Charge          : {0}%   status {1}" -f $b.EstimatedChargeRemaining, $b.BatteryStatus)
        }
        try {
            $fc = (Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -EA Stop | Select-Object -First 1).FullChargedCapacity
            $dc = (Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData      -EA Stop | Select-Object -First 1).DesignedCapacity
            if ($dc -and $fc) {
                $health = [math]::Round(($fc / $dc) * 100)
                w ("    Design capacity : {0} mWh" -f $dc)
                w ("    Full charge now : {0} mWh" -f $fc)
                w ("    Battery health  : {0}%   {1}" -f $health, $(if ($health -lt 70) { '<-- worn, consider replacing' } elseif ($health -lt 85) { '<-- some wear' } else { 'good' }))
            }
        } catch { }
    } else { w '  No battery - desktop or always on mains.' }
    try {
        $plan = (powercfg /getactivescheme) -join ''
        w ("  Active power plan : {0}" -f ($plan -replace '^.*\(', '' -replace '\).*$', ''))
    } catch { }
    try {
        foreach ($tz in (Get-CimInstance -Namespace root\wmi -ClassName MSAcpi_ThermalZoneTemperature -EA Stop)) {
            w ("  Thermal zone      : {0} C ({1})" -f [math]::Round(($tz.CurrentTemperature / 10) - 273.15, 1), $tz.InstanceName)
        }
    } catch { w '  Thermal sensors   : not exposed by this firmware.' }

    $step++; WAM-P $Prog $step $steps 'Hardware: audio and peripherals'
    hdr 'AUDIO AND PERIPHERALS'
    foreach ($s in (Get-CimInstance Win32_SoundDevice -EA SilentlyContinue)) { w ("  Audio             : {0}  ({1})" -f $s.Name, $s.Status) }
    $usb = @(Get-CimInstance Win32_USBController -EA SilentlyContinue)
    w ("  USB controllers   : {0}" -f $usb.Count)
    foreach ($k in (Get-CimInstance Win32_Keyboard -EA SilentlyContinue)) { w ("  Keyboard          : {0}" -f $k.Description) }
    foreach ($m in (Get-CimInstance Win32_PointingDevice -EA SilentlyContinue)) { w ("  Pointing device   : {0}" -f $m.Name) }
    foreach ($pr in (Get-CimInstance Win32_Printer -EA SilentlyContinue)) { w ("  Printer           : {0}{1}" -f $pr.Name, $(if ($pr.Default) { '  (default)' } else { '' })) }

    $step++; WAM-P $Prog $step $steps 'Hardware: device problems'
    hdr 'DEVICES REPORTING A PROBLEM'
    $bad = @(Get-CimInstance Win32_PnPEntity -EA SilentlyContinue | Where-Object { $_.ConfigManagerErrorCode -ne 0 })
    if ($bad) {
        foreach ($b in $bad) { w ("  [code {0,-2}] {1}" -f $b.ConfigManagerErrorCode, $b.Name) }
    } else { w '  None - every device reports OK.' }

    $step++; WAM-P $Prog $step $steps 'Hardware: Windows licensing'
    hdr 'WINDOWS LICENSING'
    try {
        $lic = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND Name LIKE 'Windows%'" -EA Stop | Select-Object -First 1
        $st = switch ([int]$lic.LicenseStatus) { 0 {'Unlicensed'} 1 {'Licensed'} 2 {'Initial grace'} 3 {'Additional grace'} 4 {'Non-genuine grace'} 5 {'Notification'} 6 {'Extended grace'} default {'Unknown'} }
        w ("  Product           : {0}" -f $lic.Name)
        w ("  Status            : {0}" -f $st)
        w ("  Partial key       : xxxxx-xxxxx-xxxxx-xxxxx-{0}" -f $lic.PartialProductKey)
        w ("  Channel           : {0}" -f $lic.ProductKeyChannel)
    } catch { w '  Licensing information unavailable.' }

    $step++; WAM-P $Prog $step $steps 'Hardware: uptime'
    hdr 'UPTIME'
    if (-not $os -or -not $os.LastBootUpTime) { $os = [pscustomobject]@{ LastBootUpTime = (Get-Date) } }
    $up = (Get-Date) - $os.LastBootUpTime
    w ("  Last boot         : {0:yyyy-MM-dd HH:mm}" -f $os.LastBootUpTime)
    w ("  Uptime            : {0} days {1} hours {2} minutes" -f $up.Days, $up.Hours, $up.Minutes)
    try {
        $fast = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -EA Stop).HiberbootEnabled
        w ("  Fast startup      : {0}  (when on, 'uptime' can look longer than it is)" -f $(if ($fast -eq 1) { 'ON' } else { 'off' }))
    } catch { }

    $step++; WAM-P $Prog $steps $steps 'Hardware scan complete'
    w ''
    w ("  Report generated {0:yyyy-MM-dd HH:mm} on {1}" -f (Get-Date), $env:COMPUTERNAME)
    $sb.ToString()
}
'@

# ============================================================================
#  LIB 7 - MEMORY, GPU AND SYSTEM CACHES
#  Note on CPU cache: L1/L2/L3 live on the processor die and are flushed by the
#  hardware itself thousands of times a second. There is nothing for software to
#  clear there. What people mean by "CPU cache" on Windows is the standby list,
#  process working sets, the file system cache and prefetch data - all below.
# ============================================================================
$script:Lib7 = @'
function WAM-Mem-State {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $pf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
    $totalMB = if ($os) { [math]::Round($os.TotalVisibleMemorySize / 1KB, 0) } else { 0 }
    $availMB = if ($pf -and $pf.AvailableMBytes) { [int]$pf.AvailableMBytes }
               elseif ($os) { [math]::Round($os.FreePhysicalMemory / 1KB, 0) } else { 0 }
    $standby = 0; $modified = 0; $free = 0; $cache = 0
    if ($pf) {
        $standby  = [math]::Round((([double]$pf.StandbyCacheCoreBytes) + ([double]$pf.StandbyCacheNormalPriorityBytes) + ([double]$pf.StandbyCacheReserveBytes)) / 1MB, 0)
        $modified = [math]::Round(([double]$pf.ModifiedPageListBytes) / 1MB, 0)
        $free     = [math]::Round(([double]$pf.FreeAndZeroPageListBytes) / 1MB, 0)
        $cache    = [math]::Round(([double]$pf.CacheBytes) / 1MB, 0)
    }
    [pscustomobject]@{
        TotalMB    = $totalMB
        AvailMB    = $availMB
        InUseMB    = [math]::Max(0.0, [double]($totalMB - $availMB))
        StandbyMB  = $standby
        ModifiedMB = $modified
        FreeMB     = $free
        CacheMB    = $cache
        CachedMB   = $standby + $modified
    }
}

function WAM-Mem-Clean {
    param([string[]]$Steps)
    if (-not $Steps) { $Steps = @('workingsets','modified','standby','filecache') }
    $before = WAM-Mem-State
    $log = New-Object System.Collections.Generic.List[string]
    $i = 0
    foreach ($st in $Steps) {
        $i++
        switch ($st) {
            'workingsets' {
                WAM-P $Prog $i $Steps.Count 'Trimming every process working set...'
                $n = [WAM.Mem]::TrimAllWorkingSets()
                $log.Add("Working sets trimmed on $n process(es).")
            }
            'modified' {
                WAM-P $Prog $i $Steps.Count 'Flushing the modified page list to disk...'
                $log.Add("Flush modified page list: $([WAM.Mem]::MemoryCommand(3))")
            }
            'standby' {
                WAM-P $Prog $i $Steps.Count 'Purging the standby list (cached memory)...'
                $log.Add("Purge standby list: $([WAM.Mem]::MemoryCommand(4))")
            }
            'lowstandby' {
                WAM-P $Prog $i $Steps.Count 'Purging low-priority standby memory...'
                $log.Add("Purge low-priority standby: $([WAM.Mem]::MemoryCommand(5))")
            }
            'emptysets' {
                WAM-P $Prog $i $Steps.Count 'Asking the kernel to empty all working sets...'
                $log.Add("Kernel empty working sets: $([WAM.Mem]::MemoryCommand(2))")
            }
            'filecache' {
                WAM-P $Prog $i $Steps.Count 'Clearing the file system cache...'
                $log.Add("File system cache: $([WAM.Mem]::ClearFileSystemCache())")
            }
        }
    }
    Start-Sleep -Milliseconds 900
    $after = WAM-Mem-State
    [pscustomobject]@{ Before = $before; After = $after; Log = @($log) }
}

# ---------------------------------------------------------------- GPU caches
function WAM-Gpu-CacheDirs {
    $lp = $env:LOCALAPPDATA; $ap = $env:APPDATA; $pd = $env:ProgramData
    @(
        @{ K='gpu-d3d';      N='DirectX shader cache (D3DSCache)';   P="$lp\D3DSCache" }
        @{ K='gpu-dxsc';     N='DirectX shader cache (Microsoft)';   P="$lp\Microsoft\DirectX Shader Cache" }
        @{ K='gpu-nv-dx';    N='NVIDIA DirectX shader cache';        P="$lp\NVIDIA\DXCache" }
        @{ K='gpu-nv-gl';    N='NVIDIA OpenGL shader cache';         P="$lp\NVIDIA\GLCache" }
        @{ K='gpu-nv-comp';  N='NVIDIA compute cache';               P="$ap\NVIDIA\ComputeCache" }
        @{ K='gpu-nv-nvc';   N='NVIDIA driver cache (NV_Cache)';     P="$lp\NVIDIA Corporation\NV_Cache" }
        @{ K='gpu-amd-dx';   N='AMD DirectX shader cache';           P="$lp\AMD\DxCache" }
        @{ K='gpu-amd-dxc';  N='AMD DXC cache';                      P="$lp\AMD\DxcCache" }
        @{ K='gpu-amd-gl';   N='AMD OpenGL shader cache';            P="$lp\AMD\GLCache" }
        @{ K='gpu-amd-vk';   N='AMD Vulkan shader cache';            P="$lp\AMD\VkCache" }
        @{ K='gpu-intel';    N='Intel shader cache';                 P="$lp\Intel\ShaderCache" }
        @{ K='gpu-intel-gl'; N='Intel OpenGL cache';                 P="$lp\Intel\GLCache" }
        @{ K='gpu-steam';    N='Steam shader pre-cache';             P="$pd\Steam\shadercache" }
        @{ K='gpu-nvngx';    N='NVIDIA DLSS / NGX cache';            P="$pd\NVIDIA\NGXCore" }
        @{ K='gpu-unreal';   N='Unreal Engine derived data cache';   P="$lp\UnrealEngine\Common\DerivedDataCache" }
        @{ K='gpu-unity';    N='Unity shader cache';                 P="$lp\Unity\cache" }
        @{ K='gpu-dxil';     N='DirectX Intermediate cache';         P="$lp\Temp\NVIDIA Corporation\NV_Cache" }
    )
}

function WAM-Clear-Folder {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @{ Files = 0; MB = 0.0; Note = 'not present' } }
    $before = WAM-FolderSize $Path 6
    $n = 0
    Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop; $n++ } catch { }
    }
    $after = WAM-FolderSize $Path 6
    @{ Files = $n; MB = [math]::Max(0.0, [double]($before - $after)); Note = '' }
}

# ------------------------------------------------------------- the task list
function WAM-Get-CacheTasks {
    $out = New-Object System.Collections.Generic.List[object]
    function addTask($k, $n, $d, $imp, $pick, $size) {
        $t = New-Object WAM.TaskItem
        $t.Key = $k; $t.Name = $n; $t.Detail = $d; $t.Impact = $imp; $t.Selected = $pick; $t.SizeMB = $size
        $t.Safety = if ($k -in 'gpu-driver','sys-eventlog','sys-compstore') { 'Risky' }
                    elseif ($k -in 'sys-icon','sys-store','sys-clip','sys-wu') { 'Careful' } else { 'Safe' }
        $t.Plain  = $imp
        $t.Result = ''
        $out.Add($t)
    }

    $m = WAM-Mem-State
    WAM-P $Prog 1 3 'Measuring memory...'
    addTask 'mem-standby'     'RAM: purge standby list (cached memory)' `
        "Frees the $($m.StandbyMB) MB Windows is holding as file cache. This is what 'cached' means in Task Manager." `
        'Instant, safe. Next reads come from disk once.' $true $m.StandbyMB
    addTask 'mem-workingsets' 'RAM: trim every process working set' `
        'Asks every running process to hand back pages it is not actively using.' `
        'Instant, safe. Apps page back in as you use them.' $true 0
    addTask 'mem-modified'    'RAM: flush modified page list' `
        "Writes the $($m.ModifiedMB) MB of dirty pages to disk so they can be freed." `
        'Brief disk write.' $true $m.ModifiedMB
    addTask 'mem-filecache'   'RAM: clear the file system cache' `
        "Releases the $($m.CacheMB) MB the kernel holds for file data." `
        'Safe. Disk reads are slower for a moment.' $true $m.CacheMB
    addTask 'mem-lowstandby'  'RAM: purge low-priority standby only' `
        'Gentler version - drops only the low-priority cached pages.' `
        'Use instead of a full purge if you want to keep hot cache.' $false 0

    WAM-P $Prog 2 3 'Measuring GPU shader caches...'
    foreach ($g in (WAM-Gpu-CacheDirs)) {
        if (-not (Test-Path -LiteralPath $g.P)) { continue }
        $sz = WAM-FolderSize $g.P 4
        addTask $g.K "GPU: $($g.N)" $g.P 'Safe - the driver rebuilds it while you play.' $true $sz
    }
    addTask 'gpu-driver' 'GPU: restart the display driver' `
        'Disables and re-enables every display adapter - the same reset as Win+Ctrl+Shift+B, but harder.' `
        'SCREEN GOES BLACK for a few seconds. Close full-screen games first.' $false 0

    WAM-P $Prog 3 3 'Measuring system caches...'
    addTask 'sys-dns'       'System: flush DNS resolver cache'      'ipconfig /flushdns'                     'Instant, safe.' $true 0
    addTask 'sys-arp'       'System: clear ARP cache'               'netsh interface ip delete arpcache'     'Instant, safe.' $true 0
    addTask 'sys-nbt'       'System: clear NetBIOS name cache'      'nbtstat -R and -RR'                     'Instant, safe.' $true 0
    addTask 'sys-icon'      'System: rebuild icon and thumbnail cache' 'Deletes iconcache*/thumbcache* and restarts Explorer.' 'Your taskbar blinks. Safe.' $true (WAM-FolderSize "$env:LOCALAPPDATA\Microsoft\Windows\Explorer" 4)
    addTask 'sys-font'      'System: rebuild font cache'            'Stops the Font Cache service, clears it, starts it again.' 'Safe.' $true (WAM-FolderSize "$env:SystemRoot\ServiceProfiles\LocalService\AppData\Local\FontCache" 4)
    addTask 'sys-prefetch'  'System: clear prefetch data'           "$env:SystemRoot\Prefetch"               'Safe. First app launches are slower for a few boots.' $true (WAM-FolderSize "$env:SystemRoot\Prefetch" 4)
    addTask 'sys-store'     'System: reset Microsoft Store cache'   'wsreset.exe'                            'Opens the Store when done.' $false 0
    addTask 'sys-wu'        'System: clear Windows Update cache'    'Stops wuauserv and BITS, empties SoftwareDistribution\Download.' 'Safe - updates re-download.' $true (WAM-FolderSize "$env:SystemRoot\SoftwareDistribution\Download" 5)
    addTask 'sys-do'        'System: clear Delivery Optimization cache' 'Peer-to-peer update chunks.'        'Safe.' $true 0
    addTask 'sys-clip'      'System: clear the clipboard'           'Drops whatever is currently copied.'    'Instant.' $false 0
    addTask 'sys-eventlog'  'System: clear all Windows event logs'  'Wipes every event log on the machine.'  'You lose all troubleshooting history.' $false 0
    addTask 'sys-compstore' 'System: compact the component store (WinSxS)' 'DISM /StartComponentCleanup /ResetBase' 'Takes 5-20 minutes. Old updates can no longer be uninstalled.' $false 0

    ,$out
}

function WAM-Run-CacheTask {
    param($Task)
    try {
        $k = $Task.Key
        if ($k -like 'gpu-*' -and $k -ne 'gpu-driver') {
            $dir = ($null)
            foreach ($g in (WAM-Gpu-CacheDirs)) { if ($g.K -eq $k) { $dir = $g.P; break } }
            $r = WAM-Clear-Folder $dir
            if ($r.Note) { return "nothing there" }
            return "cleared $($r.Files) item(s), about $([math]::Round($r.MB,1)) MB"
        }
        switch ($k) {
            'mem-standby'     { $r = WAM-Mem-Clean -Steps @('standby');     return ("freed {0} MB - {1}" -f ($r.After.AvailMB - $r.Before.AvailMB), ($r.Log -join '; ')) }
            'mem-workingsets' { $r = WAM-Mem-Clean -Steps @('workingsets'); return ("freed {0} MB - {1}" -f ($r.After.AvailMB - $r.Before.AvailMB), ($r.Log -join '; ')) }
            'mem-modified'    { $r = WAM-Mem-Clean -Steps @('modified');    return ("freed {0} MB - {1}" -f ($r.After.AvailMB - $r.Before.AvailMB), ($r.Log -join '; ')) }
            'mem-filecache'   { $r = WAM-Mem-Clean -Steps @('filecache');   return ("freed {0} MB - {1}" -f ($r.After.AvailMB - $r.Before.AvailMB), ($r.Log -join '; ')) }
            'mem-lowstandby'  { $r = WAM-Mem-Clean -Steps @('lowstandby');  return ("freed {0} MB - {1}" -f ($r.After.AvailMB - $r.Before.AvailMB), ($r.Log -join '; ')) }
            'gpu-driver' {
                $devs = @(Get-PnpDevice -Class Display -Status OK -ErrorAction Stop)
                foreach ($d in $devs) {
                    Disable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction SilentlyContinue
                    Start-Sleep -Seconds 3
                    Enable-PnpDevice  -InstanceId $d.InstanceId -Confirm:$false -ErrorAction SilentlyContinue
                }
                return "restarted $($devs.Count) display adapter(s)"
            }
            'sys-dns'   { $o = WAM-Run 'ipconfig.exe' @('/flushdns') 30; return (WAM-LastLine $o) }
            'sys-arp'   { $o = WAM-Run 'netsh.exe' @('interface','ip','delete','arpcache') 30; return (WAM-LastLine $o) }
            'sys-nbt'   { $null = WAM-Run 'nbtstat.exe' @('-R') 30; $o = WAM-Run 'nbtstat.exe' @('-RR') 30; return 'NetBIOS name cache purged and released' }
            'sys-clip'  { $null = WAM-Run 'cmd.exe' @('/c','echo off | clip') 15; return 'clipboard cleared' }
            'sys-store' { Start-Process 'wsreset.exe' -ErrorAction SilentlyContinue; return 'wsreset started - the Store opens when it finishes' }
            'sys-do'    {
                try { Delete-DeliveryOptimizationCache -Force -ErrorAction Stop; return 'Delivery Optimization cache deleted' }
                catch { $r = WAM-Clear-Folder "$env:SystemRoot\SoftwareDistribution\DeliveryOptimization"; return "cleared $($r.Files) item(s), $([math]::Round($r.MB,1)) MB" }
            }
            'sys-prefetch' { $r = WAM-Clear-Folder "$env:SystemRoot\Prefetch"; return "cleared $($r.Files) item(s), $([math]::Round($r.MB,1)) MB" }
            'sys-icon' {
                $ex = "$env:LOCALAPPDATA\Microsoft\Windows\Explorer"
                Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 800
                $n = 0
                foreach ($pat in 'iconcache*','thumbcache*') {
                    Get-ChildItem -LiteralPath $ex -Filter $pat -Force -ErrorAction SilentlyContinue | ForEach-Object {
                        try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop; $n++ } catch { }
                    }
                }
                Start-Process explorer.exe
                return "deleted $n cache file(s) and restarted Explorer"
            }
            'sys-font' {
                Stop-Service -Name FontCache -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 500
                $r = WAM-Clear-Folder "$env:SystemRoot\ServiceProfiles\LocalService\AppData\Local\FontCache"
                Remove-Item "$env:SystemRoot\System32\FNTCACHE.DAT" -Force -ErrorAction SilentlyContinue
                Start-Service -Name FontCache -ErrorAction SilentlyContinue
                return "font cache rebuilt ($($r.Files) file(s), $([math]::Round($r.MB,1)) MB)"
            }
            'sys-wu' {
                Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue
                Stop-Service -Name bits     -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 700
                $r = WAM-Clear-Folder "$env:SystemRoot\SoftwareDistribution\Download"
                Start-Service -Name bits     -ErrorAction SilentlyContinue
                Start-Service -Name wuauserv -ErrorAction SilentlyContinue
                return "cleared $($r.Files) item(s), $([math]::Round($r.MB,1)) MB, services restarted"
            }
            'sys-eventlog' {
                $ok = 0; $fail = 0
                foreach ($l in (& wevtutil.exe el 2>$null)) {
                    try { & wevtutil.exe cl "$l" 2>$null; if ($LASTEXITCODE -eq 0) { $ok++ } else { $fail++ } } catch { $fail++ }
                }
                return "$ok log(s) cleared, $fail could not be cleared"
            }
            'sys-compstore' {
                $o = WAM-Run 'dism.exe' @('/online','/Cleanup-Image','/StartComponentCleanup','/ResetBase','/Quiet') 2400
                return "DISM exit $($o.Code) - $(WAM-LastLine $o)"
            }
            default { return 'no action for this row' }
        }
    } catch {
        return "FAILED: $($_.Exception.Message)"
    }
}
'@

# ============================================================================
#  LIB 8 - PRIVACY TWEAKS
#  Every entry says exactly what it changes AND what stops working if you
#  apply it. Entries flagged MakesManaged write a Group Policy key, which is
#  the thing that makes Windows report "managed by your organisation".
# ============================================================================
$script:Lib8 = @'
function WAM-Reg-Get {
    param([string]$Path, [string]$Name)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $p = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $p) { return $null }
    $p.$Name
}

function WAM-Reg-Set {
    param([string]$Path, [string]$Name, [string]$Type, $Value)
    if ("$Value" -eq 'DELETE') {
        if (Test-Path -LiteralPath $Path) { Remove-ItemProperty -LiteralPath $Path -Name $Name -Force -ErrorAction SilentlyContinue }
        return
    }
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force -ErrorAction Stop | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Name -PropertyType $Type -Value $Value -Force -ErrorAction Stop | Out-Null
}

function WAM-Reg-Backup {
    param([string]$Path, [string]$BackupDir, [string]$Label)
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return '' }
        $native = $Path -replace '^HKLM:', 'HKEY_LOCAL_MACHINE' -replace '^HKCU:', 'HKEY_CURRENT_USER'
        $safe = ($Label -replace '[^\w\.-]', '_')
        $file = Join-Path $BackupDir ("tweak_{0}_{1}.reg" -f $safe, (Get-Date -Format 'yyyyMMdd-HHmmss'))
        & reg.exe export $native $file /y 2>$null | Out-Null
        if (Test-Path $file) { return $file }
        return ''
    } catch { return '' }
}

# --------------------------------------------------------------- the catalogue
# K=key  C=category  N=name  D=what it changes  E=what you lose  M=writes a Group Policy key
# R=registry ops @{P=path;N=value;T=type;On=applied value;Off=default ('DELETE' removes it)}
# S=services to disable   T=scheduled tasks to disable
function WAM-Tweak-Table {
@(
 @{K='tel-level'; C='Data sent to Microsoft'; M=$true
   N='Diagnostic data down to the minimum'
   D='Policies\Microsoft\Windows\DataCollection\AllowTelemetry = 0'
   E='Windows Insider builds stop working and Feedback Hub loses most of its function. On Home and Pro, 0 is treated as 1 (Required) - Microsoft still receives the basic set; only Enterprise/Education honour a true 0.'
   R=@(@{P='HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection';N='AllowTelemetry';T='DWord';On=0;Off='DELETE'},
       @{P='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection';N='AllowTelemetry';T='DWord';On=0;Off='DELETE'})}

 @{K='tel-diagtrack'; C='Data sent to Microsoft'
   N='Stop the Connected User Experiences and Telemetry service'
   D='Sets the DiagTrack service to Disabled and stops it'
   E='Feedback Hub stops submitting, Windows Insider stops working, and a few Store troubleshooters lose their logs. Windows Update, activation and Defender are unaffected.'
   S=@('DiagTrack')}

 @{K='tel-dmwap'; C='Data sent to Microsoft'
   N='Stop the WAP Push message routing service'
   D='Sets dmwappushservice to Disabled'
   E='Breaks mobile-device-management enrolment and remote wipe. Nothing else uses it on a personal PC.'
   S=@('dmwappushservice')}

 @{K='tel-ceip'; C='Data sent to Microsoft'
   N='Disable the Customer Experience Improvement tasks'
   D='Disables the Consolidator, UsbCeip, KernelCeipTask and DiskDiagnosticDataCollector scheduled tasks'
   E='No usage statistics are uploaded. You also lose the automatic disk-diagnostic warning that can predict a failing drive - the Hardware tab SMART reading still covers that.'
   T=@('\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
       '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
       '\Microsoft\Windows\Customer Experience Improvement Program\KernelCeipTask',
       '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector')}

 @{K='tel-wer'; C='Data sent to Microsoft'; M=$true
   N='Turn off Windows Error Reporting'
   D='Policies\Microsoft\Windows\Windows Error Reporting\Disabled = 1'
   E='Crash reports are no longer sent to Microsoft. Some vendor support tools read WER data and will find nothing. Stability itself is unaffected - the crash still happens, it is just not reported.'
   R=@(@{P='HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting';N='Disabled';T='DWord';On=1;Off=0})}

 @{K='ad-id'; C='Ads and suggestions'
   N='Turn off the advertising ID'
   D='AdvertisingInfo\Enabled = 0 for your account (not a policy key)'
   E='You still see the same number of ads - they just stop being tailored to you. Nothing breaks.'
   R=@(@{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\AdvertisingInfo';N='Enabled';T='DWord';On=0;Off=1})}

 @{K='ad-tailored'; C='Ads and suggestions'
   N='Stop tailored experiences using diagnostic data'
   D='Privacy\TailoredExperiencesWithDiagnosticDataEnabled = 0'
   E='Windows stops using your diagnostic data to personalise tips, ads and recommendations. No feature stops working.'
   R=@(@{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Privacy';N='TailoredExperiencesWithDiagnosticDataEnabled';T='DWord';On=0;Off=1})}

 @{K='ad-suggest'; C='Ads and suggestions'
   N='Remove suggested apps, tips and Spotlight content'
   D='Turns off the ContentDeliveryManager suggestion feeds'
   E='No app suggestions in Start, no "tips about Windows" notifications, no rotating Spotlight lock-screen pictures (your lock screen keeps whatever image is set). Silent apps Microsoft pre-installs stop appearing.'
   R=@(@{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';N='SilentInstalledAppsEnabled';T='DWord';On=0;Off=1},
       @{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';N='SystemPaneSuggestionsEnabled';T='DWord';On=0;Off=1},
       @{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';N='SubscribedContent-338388Enabled';T='DWord';On=0;Off=1},
       @{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';N='SubscribedContent-338389Enabled';T='DWord';On=0;Off=1},
       @{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';N='SubscribedContent-353698Enabled';T='DWord';On=0;Off=1},
       @{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager';N='RotatingLockScreenOverlayEnabled';T='DWord';On=0;Off=1})}

 @{K='search-web'; C='Search'
   N='Remove web results from Start menu search'
   D='Explorer\DisableSearchBoxSuggestions = 1 and BingSearchEnabled = 0'
   E='Start search only finds your apps, settings and files. No Bing results, no Copilot answers in the search box. Local search gets noticeably faster.'
   R=@(@{P='HKCU:\SOFTWARE\Policies\Microsoft\Windows\Explorer';N='DisableSearchBoxSuggestions';T='DWord';On=1;Off='DELETE'},
       @{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Search';N='BingSearchEnabled';T='DWord';On=0;Off=1},
       @{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Search';N='CortanaConsent';T='DWord';On=0;Off=1})}

 @{K='act-history'; C='Activity and history'; M=$true
   N='Turn off activity history and Timeline'
   D='Policies\Microsoft\Windows\System EnableActivityFeed / PublishUserActivities / UploadUserActivities = 0'
   E='Timeline disappears and "pick up where you left off" across your devices stops. Recent files inside individual apps still work.'
   R=@(@{P='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';N='EnableActivityFeed';T='DWord';On=0;Off='DELETE'},
       @{P='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';N='PublishUserActivities';T='DWord';On=0;Off='DELETE'},
       @{P='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';N='UploadUserActivities';T='DWord';On=0;Off='DELETE'})}

 @{K='act-clipboard'; C='Activity and history'; M=$true
   N='Turn off clipboard history and cross-device clipboard'
   D='Policies\Microsoft\Windows\System AllowClipboardHistory / AllowCrossDeviceClipboard = 0'
   E='Win+V stops showing your clipboard history, and copying on one device no longer pastes on another. Ordinary copy and paste is unaffected.'
   R=@(@{P='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';N='AllowClipboardHistory';T='DWord';On=0;Off='DELETE'},
       @{P='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';N='AllowCrossDeviceClipboard';T='DWord';On=0;Off='DELETE'})}

 @{K='act-inking'; C='Activity and history'
   N='Stop inking and typing personalisation'
   D='Personalization\Settings AcceptedPrivacyPolicy = 0 and the InputPersonalization flags'
   E='Windows stops building a personal dictionary from what you type and write. Autocorrect and handwriting recognition get gradually less accurate for your own vocabulary and names.'
   R=@(@{P='HKCU:\SOFTWARE\Microsoft\Personalization\Settings';N='AcceptedPrivacyPolicy';T='DWord';On=0;Off=1},
       @{P='HKCU:\SOFTWARE\Microsoft\InputPersonalization';N='RestrictImplicitTextCollection';T='DWord';On=1;Off=0},
       @{P='HKCU:\SOFTWARE\Microsoft\InputPersonalization';N='RestrictImplicitInkCollection';T='DWord';On=1;Off=0},
       @{P='HKCU:\SOFTWARE\Microsoft\InputPersonalization\TrainedDataStore';N='HarvestContacts';T='DWord';On=0;Off=1})}

 @{K='act-speech'; C='Activity and history'
   N='Turn off online speech recognition'
   D='Speech_OneCore\Settings\OnlineSpeechPrivacy HasAccepted = 0'
   E='Cloud dictation and voice typing stop. Offline speech recognition still works, just less accurately, and Narrator is unaffected.'
   R=@(@{P='HKCU:\SOFTWARE\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy';N='HasAccepted';T='DWord';On=0;Off=1})}

 @{K='loc-off'; C='Location'; M=$true
   N='Turn off the location service'
   D='Policies\Microsoft\Windows\LocationAndSensors\DisableLocation = 1'
   E='Maps cannot find you, Find My Device stops working, weather and news lose your area, and the clock can no longer set your time zone automatically. Set the time zone by hand afterwards.'
   R=@(@{P='HKLM:\SOFTWARE\Policies\Microsoft\Windows\LocationAndSensors';N='DisableLocation';T='DWord';On=1;Off='DELETE'},
       @{P='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location';N='Value';T='String';On='Deny';Off='Allow'})}

 @{K='ai-copilot'; C='Copilot and AI'; M=$true
   N='Turn off Windows Copilot'
   D='Policies\Microsoft\Windows\WindowsCopilot\TurnOffWindowsCopilot = 1'
   E='The Copilot button and panel disappear. Copilot in Edge and on the web still works if you sign in there.'
   R=@(@{P='HKCU:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot';N='TurnOffWindowsCopilot';T='DWord';On=1;Off='DELETE'})}

 @{K='ai-recall'; C='Copilot and AI'; M=$true
   N='Turn off Recall and AI data analysis'
   D='Policies\Microsoft\Windows\WindowsAI\DisableAIDataAnalysis = 1'
   E='Recall stops taking periodic snapshots of your screen and its timeline search becomes unavailable. Only applies to Copilot+ PCs; harmless everywhere else.'
   R=@(@{P='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI';N='DisableAIDataAnalysis';T='DWord';On=1;Off='DELETE'},
       @{P='HKCU:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI';N='DisableAIDataAnalysis';T='DWord';On=1;Off='DELETE'})}

 @{K='net-do'; C='Network'; M=$true
   N='Stop sharing updates with other PCs (Delivery Optimization)'
   D='DeliveryOptimization\DODownloadMode = 0 (Microsoft only)'
   E='Updates download only from Microsoft. On a single-PC connection this changes nothing; on a household with several PCs each one downloads its own copy, so total download traffic goes up. Your upload bandwidth stops being used.'
   R=@(@{P='HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization';N='DODownloadMode';T='DWord';On=0;Off='DELETE'})}

 @{K='net-wifisense'; C='Network'
   N='Turn off Wi-Fi Sense hotspot reporting'
   D='WcmSvc\wifinetworkmanager\config AutoConnectAllowedOEM = 0'
   E='Windows stops auto-connecting to suggested open hotspots. Note that the original Wi-Fi Sense - sharing your saved networks with contacts - was removed by Microsoft back in Windows 10 1803, so on current Windows 11 this often changes nothing and simply reports Applied.'
   R=@(@{P='HKLM:\SOFTWARE\Microsoft\PolicyManager\default\WiFi\AllowWiFiHotSpotReporting';N='Value';T='DWord';On=0;Off=1},
       @{P='HKLM:\SOFTWARE\Microsoft\PolicyManager\default\WiFi\AllowAutoConnectToWiFiSenseHotspots';N='Value';T='DWord';On=0;Off=1})}

 @{K='net-llmnr'; C='Network'; M=$true
   N='Stop LLMNR name broadcasts'
   D='Policies\Microsoft\Windows NT\DNSClient\EnableMulticast = 0'
   E='Your PC stops shouting hostname lookups across the local network - this is the leak that name-poisoning attacks rely on. Some older home NAS boxes and printers that are found only by LLMNR may need their IP address typed in instead.'
   R=@(@{P='HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient';N='EnableMulticast';T='DWord';On=0;Off='DELETE'})}

 @{K='net-remote'; C='Network'; M=$true
   N='Turn off Remote Assistance and Remote Registry'
   D='Terminal Server\fAllowToGetHelp = 0 and RemoteRegistry set to Disabled'
   E='Nobody can start a Windows Remote Assistance session with you, and no other machine can read this PC registry over the network. Remote Desktop is a separate setting and is not touched.'
   R=@(@{P='HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance';N='fAllowToGetHelp';T='DWord';On=0;Off=1})
   S=@('RemoteRegistry')}

 @{K='app-background'; C='App permissions'
   N='Stop Store apps running in the background'
   D='Search\BackgroundAppGlobalToggle = 0'
   E='Store apps stop refreshing when closed, so live tiles go stale and some apps deliver notifications late or not at all. Battery life improves. Desktop programs are unaffected.'
   R=@(@{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications';N='GlobalUserDisabled';T='DWord';On=1;Off=0})}

 @{K='app-accountinfo'; C='App permissions'
   N='Deny apps access to your account info'
   D='CapabilityAccessManager\ConsentStore\userAccountInformation = Deny'
   E='Apps can no longer read your name, picture and other account details. Mail, Calendar and People may prompt you to sign in again.'
   R=@(@{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\userAccountInformation';N='Value';T='String';On='Deny';Off='Allow'})}

 @{K='edge-tel'; C='Browsers'; M=$true
   N='Turn off Microsoft Edge telemetry and personalisation'
   D='Policies\Microsoft\Edge - diagnostic, personalisation and shopping reporting off'
   E='WARNING: any Edge policy makes edge://settings show "Your browser is managed by your organisation" - the browser version of the banner you want gone. Edge stops sending browsing telemetry and stops personalising ads and shopping offers. Sync and sign-in still work.'
   R=@(@{P='HKLM:\SOFTWARE\Policies\Microsoft\Edge';N='MetricsReportingEnabled';T='DWord';On=0;Off='DELETE'},
       @{P='HKLM:\SOFTWARE\Policies\Microsoft\Edge';N='PersonalizationReportingEnabled';T='DWord';On=0;Off='DELETE'},
       @{P='HKLM:\SOFTWARE\Policies\Microsoft\Edge';N='ShoppingSurfaceEnabled';T='DWord';On=0;Off='DELETE'},
       @{P='HKLM:\SOFTWARE\Policies\Microsoft\Edge';N='SendSiteInfoToImproveServices';T='DWord';On=0;Off='DELETE'},
       @{P='HKLM:\SOFTWARE\Policies\Microsoft\Edge';N='DiagnosticData';T='DWord';On=0;Off='DELETE'})}

 @{K='app-smartscreen'; C='Browsers'
   N='Turn off SmartScreen URL reporting for Store apps'
   D='AppHost\EnableWebContentEvaluation = 0'
   E='Store apps stop sending the web addresses they open to Microsoft for reputation checking. You lose that layer of malicious-URL warning inside Store apps. Edge and Defender SmartScreen are separate and stay on.'
   R=@(@{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppHost';N='EnableWebContentEvaluation';T='DWord';On=0;Off=1})}

 @{K='sync-off'; C='Account sync'
   N='Stop syncing settings to your Microsoft account'
   D='SettingSync\SyncPolicy = 5 (sync disabled)'
   E='Themes, passwords, language settings and preferences stop travelling with your Microsoft account. Signing in on a new PC gives you a fresh default profile.'
   R=@(@{P='HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\SettingSync';N='SyncPolicy';T='DWord';On=5;Off=1})}
)
}

# ------------------------------------------------------------- state + engine
function WAM-AsArray {
    param($X)
    if ($null -eq $X) { return @() }
    @($X | Where-Object { $null -ne $_ })
}

function WAM-Tweak-State {
    param($T)
    $total = 0; $on = 0
    foreach ($r in (WAM-AsArray $T.R)) {
        $total++
        $cur = WAM-Reg-Get $r.P $r.N
        if ("$cur" -eq "$($r.On)") { $on++ }
    }
    foreach ($sv in (WAM-AsArray $T.S)) {
        $total++
        $s = Get-CimInstance Win32_Service -Filter "Name='$sv'" -ErrorAction SilentlyContinue
        if (-not $s) { $on++ }                       # absent counts as already off
        elseif ($s.StartMode -eq 'Disabled') { $on++ }
    }
    foreach ($tk in (WAM-AsArray $T.T)) {
        $total++
        $leaf = Split-Path $tk -Leaf
        $fold = Split-Path $tk -Parent
        if (-not $fold.EndsWith('\')) { $fold = $fold + '\' }
        $st = Get-ScheduledTask -TaskName $leaf -TaskPath $fold -ErrorAction SilentlyContinue
        if (-not $st) { $on++ }
        elseif ($st.State -eq 'Disabled') { $on++ }
    }
    if ($total -eq 0) { return 'n/a' }
    if ($on -eq 0)      { return 'Not applied' }
    if ($on -eq $total) { return 'Applied' }
    "Partly ($on of $total)"
}

function WAM-Get-Tweaks {
    $out = New-Object System.Collections.Generic.List[object]
    $tbl = WAM-Tweak-Table
    $i = 0
    foreach ($t in $tbl) {
        $i++
        WAM-P $Prog $i $tbl.Count "Reading current setting: $($t.N)"
        $w = New-Object WAM.TweakItem
        $w.Key          = $t.K
        $w.Category     = $t.C
        $w.Name         = $t.N
        $w.Detail       = $t.D
        $w.Effect       = $t.E
        $w.MakesManaged = [bool]$t.M
        $w.Safety       = if ($t.K -in 'loc-off','net-remote','net-llmnr','app-background') { 'Careful' }
                          elseif ($t.M) { 'Careful' } else { 'Safe' }
        $w.Plain        = $t.E
        $w.State        = WAM-Tweak-State $t
        $w.Selected     = $false
        $w.Result       = ''
        $out.Add($w)
    }
    ,$out
}

function WAM-Apply-Tweak {
    param($Item, [string]$BackupDir, [bool]$Revert = $false)
    $t = $null
    foreach ($x in (WAM-Tweak-Table)) { if ($x.K -eq $Item.Key) { $t = $x; break } }
    if (-not $t) { return 'no such tweak' }
    $done = New-Object System.Collections.Generic.List[string]
    try {
        foreach ($r in (WAM-AsArray $t.R)) {
            if (-not $Revert) { [void](WAM-Reg-Backup $r.P $BackupDir $t.K) }
            $v = if ($Revert) { $r.Off } else { $r.On }
            WAM-Reg-Set $r.P $r.N $r.T $v
            $done.Add("$($r.N)=$v")
        }
        foreach ($sv in (WAM-AsArray $t.S)) {
            $s = Get-Service -Name $sv -ErrorAction SilentlyContinue
            if (-not $s) { $done.Add("$sv not present"); continue }
            if ($Revert) {
                Set-Service -Name $sv -StartupType Manual -ErrorAction SilentlyContinue
                $done.Add("$sv set to Manual")
            } else {
                Stop-Service -Name $sv -Force -ErrorAction SilentlyContinue
                Set-Service  -Name $sv -StartupType Disabled -ErrorAction SilentlyContinue
                $done.Add("$sv stopped and disabled")
            }
        }
        foreach ($tk in (WAM-AsArray $t.T)) {
            $leaf = Split-Path $tk -Leaf
            $fold = Split-Path $tk -Parent
            if (-not $fold.EndsWith('\')) { $fold = $fold + '\' }
            if ($Revert) { Enable-ScheduledTask  -TaskName $leaf -TaskPath $fold -ErrorAction SilentlyContinue | Out-Null; $done.Add("$leaf enabled") }
            else         { Disable-ScheduledTask -TaskName $leaf -TaskPath $fold -ErrorAction SilentlyContinue | Out-Null; $done.Add("$leaf disabled") }
        }
        if ($done.Count -eq 0) { return 'nothing to change' }
        ($(if ($Revert) { 'reverted: ' } else { 'applied: ' }) + ($done -join '; '))
    } catch {
        "FAILED: $($_.Exception.Message)"
    }
}

# ============================================================================
#  "This PC is managed by your organisation"
#  That message appears whenever Windows finds ANY policy configuration - a
#  real domain / Entra ID join, an MDM enrolment, or just leftover policy
#  registry keys from a tweaking tool. These two functions tell the three
#  apart, because the fix is completely different for each.
# ============================================================================
$WAMPolicyRoots = @(
    'HKLM:\SOFTWARE\Policies',
    'HKCU:\SOFTWARE\Policies',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Policies'
)

function WAM-Get-Managed {
    $r = [ordered]@{
        DomainJoined = $false; Domain = ''; EntraJoined = $false; WorkplaceJoined = $false
        MdmEnrollments = @(); PolicyKeys = @(); LocalGpoFiles = @(); BrowserPolicies = @()
        Verdict = ''; CanClean = $false
    }
    WAM-P $Prog 1 4 'Checking domain and Entra ID join...'
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($cs) { $r.DomainJoined = [bool]$cs.PartOfDomain; $r.Domain = [string]$cs.Domain }
    $ds = ''
    try { $ds = (& dsregcmd.exe /status 2>$null | Out-String) } catch { }
    if ($ds) {
        $r.EntraJoined     = ($ds -match '(?m)^\s*AzureAdJoined\s*:\s*YES')
        $r.WorkplaceJoined = ($ds -match '(?m)^\s*WorkplaceJoined\s*:\s*YES')
        if (-not $r.DomainJoined) { $r.DomainJoined = ($ds -match '(?m)^\s*DomainJoined\s*:\s*YES') }
    }

    WAM-P $Prog 2 4 'Checking for mobile device management enrolment...'
    foreach ($k in (Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Enrollments' -ErrorAction SilentlyContinue)) {
        $p = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue
        if ($p -and $p.EnrollmentState -eq 1 -and $p.ProviderID) {
            $r.MdmEnrollments += "$($p.ProviderID)$(if ($p.UPN) { " - $($p.UPN)" })"
        }
    }

    WAM-P $Prog 3 4 'Enumerating policy registry keys...'
    foreach ($root in $WAMPolicyRoots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($sub in (Get-ChildItem -LiteralPath $root -Recurse -ErrorAction SilentlyContinue)) {
            $props = @((Get-Item -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue).Property)
            if ($props.Count -eq 0) { continue }
            $path = $sub.PSPath -replace '^Microsoft\.PowerShell\.Core\\Registry::', ''
            $r.PolicyKeys += "$path  [$($props.Count) value(s): $(($props | Select-Object -First 4) -join ', ')]"
            if ($path -match '(?i)\\(Edge|Chrome|Chromium|Firefox|BraveSoftware)\b') { $r.BrowserPolicies += $path }
        }
    }

    WAM-P $Prog 4 4 'Checking local Group Policy files...'
    foreach ($f in @("$env:SystemRoot\System32\GroupPolicy\Machine\Registry.pol",
                     "$env:SystemRoot\System32\GroupPolicy\User\Registry.pol",
                     "$env:SystemRoot\System32\GroupPolicyUsers")) {
        if (Test-Path -LiteralPath $f) {
            $sz = try { (Get-Item -LiteralPath $f -Force).Length } catch { 0 }
            $r.LocalGpoFiles += "$f$(if ($sz) { " ($sz bytes)" })"
        }
    }

    if ($r.DomainJoined -or $r.EntraJoined -or $r.WorkplaceJoined -or $r.MdmEnrollments.Count -gt 0) {
        $r.Verdict = 'GENUINELY MANAGED'
        $r.CanClean = $false
    } elseif ($r.PolicyKeys.Count -gt 0 -or $r.LocalGpoFiles.Count -gt 0) {
        $r.Verdict = 'LEFTOVER POLICIES ONLY'
        $r.CanClean = $true
    } else {
        $r.Verdict = 'NOTHING FOUND'
        $r.CanClean = $false
    }
    $r
}

function WAM-Managed-Report {
    param($M)
    $sb = New-Object Text.StringBuilder
    function p($t) { [void]$sb.AppendLine($t) }
    p '=============================================================='
    p ' WHY WINDOWS SAYS THIS PC IS MANAGED'
    p '=============================================================='
    p ("  Domain joined            : {0}{1}" -f $M.DomainJoined, $(if ($M.Domain) { "  ($($M.Domain))" } else { '' }))
    p ("  Entra ID (Azure AD) join : {0}" -f $M.EntraJoined)
    p ("  Work or school account   : {0}" -f $M.WorkplaceJoined)
    p ("  MDM enrolments           : {0}" -f $(if ($M.MdmEnrollments) { $M.MdmEnrollments -join ', ' } else { 'none' }))
    p ("  Policy registry keys     : {0}" -f $M.PolicyKeys.Count)
    p ("  Local Group Policy files : {0}" -f $M.LocalGpoFiles.Count)
    p ("  Browser policies         : {0}" -f $M.BrowserPolicies.Count)
    p ''
    p ("  VERDICT: {0}" -f $M.Verdict)
    p ''
    switch ($M.Verdict) {
        'GENUINELY MANAGED' {
            p '  This device really is enrolled with an organisation.'
            p ''
            p '  Deleting policy keys will NOT remove the banner - the management channel'
            p '  puts them straight back, and on a work device doing so may breach policy.'
            p '  The only correct routes are:'
            p '    - Settings > Accounts > Access work or school > select the account > Disconnect'
            p '    - or ask whoever administers the device to unenrol it'
            p '  Nothing has been changed.'
        }
        'LEFTOVER POLICIES ONLY' {
            p '  No real organisation - just leftover policy configuration.'
            p ''
            p '  This is what a tweaking tool, a debloat script, an old antivirus or a'
            p '  removed browser extension leaves behind. Windows sees policy keys and'
            p '  assumes somebody is managing the PC. Clearing them is safe and reversible.'
            p ''
            p '  Every key is exported to a .reg file first, so you can put it all back.'
            p ''
            p '  Note: some of these keys may be ones YOU want - Defender exclusions, for'
            p '  example, or a privacy tweak applied from this very tool. Read the list.'
        }
        default {
            p '  No domain, no enrolment and no policy keys found.'
            p '  If Windows still shows the banner, sign out and back in - the message is'
            p '  cached until the next logon.'
        }
    }
    p ''
    if ($M.PolicyKeys.Count) {
        p '--------------------------------------------------------------'
        p ' POLICY KEYS THAT CARRY SETTINGS'
        p '--------------------------------------------------------------'
        foreach ($k in $M.PolicyKeys) { p "  $k" }
        p ''
    }
    if ($M.LocalGpoFiles.Count) {
        p '--------------------------------------------------------------'
        p ' LOCAL GROUP POLICY FILES'
        p '--------------------------------------------------------------'
        foreach ($k in $M.LocalGpoFiles) { p "  $k" }
        p ''
    }
    if ($M.BrowserPolicies.Count) {
        p '--------------------------------------------------------------'
        p ' BROWSER POLICIES (these cause the in-browser managed banner)'
        p '--------------------------------------------------------------'
        foreach ($k in $M.BrowserPolicies) { p "  $k" }
    }
    $sb.ToString()
}

function WAM-Clear-OrgPolicies {
    param([string]$BackupDir, [bool]$IncludeBrowsers = $true)
    $m = WAM-Get-Managed
    if (-not $m.CanClean) {
        return "REFUSED - $($m.Verdict). Nothing was changed.`r`n" +
               "Run Diagnose for the full explanation and the correct way to unenrol."
    }
    $log = New-Object System.Collections.Generic.List[string]
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dir = Join-Path $BackupDir "PolicyBackup_$stamp"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null

    $i = 0
    foreach ($root in $WAMPolicyRoots) {
        $i++
        WAM-P $Prog $i ($WAMPolicyRoots.Count + 2) "Backing up and clearing $root"
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $native = $root -replace '^HKLM:', 'HKEY_LOCAL_MACHINE' -replace '^HKCU:', 'HKEY_CURRENT_USER'
        $file = Join-Path $dir (($root -replace '[:\\]', '_') + '.reg')
        & reg.exe export $native $file /y 2>$null | Out-Null
        if (Test-Path $file) { $log.Add("backed up $root -> $(Split-Path $file -Leaf)") }
        foreach ($sub in (Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
            if (-not $IncludeBrowsers -and $sub.PSChildName -match '(?i)^(Edge|Chrome|Chromium|Mozilla|BraveSoftware)$') {
                $log.Add("kept $($sub.PSChildName) (browser policies excluded)"); continue
            }
            try { Remove-Item -LiteralPath $sub.PSPath -Recurse -Force -ErrorAction Stop; $log.Add("removed $($sub.PSChildName) under $root") }
            catch { $log.Add("could not remove $($sub.PSChildName): $($_.Exception.Message)") }
        }
    }

    WAM-P $Prog ($WAMPolicyRoots.Count + 1) ($WAMPolicyRoots.Count + 2) 'Clearing local Group Policy files...'
    foreach ($f in @("$env:SystemRoot\System32\GroupPolicy\Machine\Registry.pol",
                     "$env:SystemRoot\System32\GroupPolicy\User\Registry.pol")) {
        if (Test-Path -LiteralPath $f) {
            try {
                Copy-Item -LiteralPath $f -Destination (Join-Path $dir (Split-Path $f -Leaf).Replace('Registry.pol', "$(Split-Path (Split-Path $f -Parent) -Leaf)-Registry.pol")) -Force -ErrorAction SilentlyContinue
                Remove-Item -LiteralPath $f -Force -ErrorAction Stop
                $log.Add("removed $f (copy kept in the backup folder)")
            } catch { $log.Add("could not remove $f - $($_.Exception.Message)") }
        }
    }

    WAM-P $Prog ($WAMPolicyRoots.Count + 2) ($WAMPolicyRoots.Count + 2) 'Refreshing policy...'
    try { & gpupdate.exe /force 2>$null | Out-Null; $log.Add('gpupdate /force completed') } catch { }

    $restore = Join-Path $dir 'RESTORE-EVERYTHING.bat'
    @('@echo off',
      'echo Restoring the policy keys that were removed...',
      'for %%f in ("%~dp0*.reg") do reg import "%%f"',
      'echo.',
      'echo Done. Sign out and back in for Windows to notice.',
      'pause') | Set-Content -Path $restore -Encoding ASCII
    $log.Add("restore script written: $restore")
    $log.Add('')
    $log.Add('Sign out and back in (or restart) - the banner is cached until the next logon.')
    ($log -join "`r`n")
}
'@

# ============================================================================
#  LIB 9 - DEEP REMOVAL
#  Uninstalling a program usually leaves its folders and settings behind. This
#  finds what belonged to the app that was just removed and clears it out,
#  while refusing to touch anything a still-installed app claims.
# ============================================================================
$script:Lib9 = @'
# Roots a leftover may legitimately live in. Nothing outside this list is ever touched.
function WAM-Removal-Roots {
    @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData,
      $env:LOCALAPPDATA, $env:APPDATA) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
}

function WAM-Norm {
    param([string]$T)
    if (-not $T) { return '' }
    ($T -replace '[^A-Za-z0-9]', '').ToLower()
}

# Is $Path safely inside one of the removal roots, and not a root itself?
function WAM-Test-Removable {
    param([string]$Path)
    if (-not $Path) { return $false }
    $p = $Path.TrimEnd('\')
    if ($p.Length -lt 8) { return $false }
    if ($p -match '(?i)^[A-Za-z]:\\?$') { return $false }
    if ($env:SystemRoot -and $p -like "$($env:SystemRoot.TrimEnd('\'))*") { return $false }
    foreach ($bad in @('Documents','Desktop','Downloads','Pictures','Videos','Music','OneDrive')) {
        if ($p -match "(?i)\\$bad(\\|$)") { return $false }
    }
    foreach ($r in (WAM-Removal-Roots)) {
        $rt = $r.TrimEnd('\')
        if ($p -eq $rt) { return $false }                 # never the root itself
        if ($p -like "$rt\*") { return $true }
    }
    # command-line tool homes count too
    foreach ($r in @((WAM-SafeJoin $env:USERPROFILE 'scoop'), (WAM-SafeJoin $env:USERPROFILE '.cargo'),
                     (WAM-SafeJoin $env:USERPROFILE 'go'))) {
        if ($r -and $p -like "$($r.TrimEnd('\'))\*") { return $true }
    }
    $false
}

# Everything on disk that appears to belong to $App and to nothing else.
function WAM-Find-Leftovers {
    param($App, $OtherApps)
    $found = New-Object System.Collections.Generic.List[string]

    # words that belong to OTHER installed apps - anything matching them is off limits
    $others = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    $otherNorm = New-Object System.Collections.Generic.List[string]
    foreach ($a in $OtherApps) {
        if ($a.InstallLocation) { [void]$others.Add($a.InstallLocation.TrimEnd('\')) }
        foreach ($t in @($a.Name, $a.Publisher)) {
            $n = WAM-Norm $t
            if ($n.Length -ge 4) { $otherNorm.Add($n) }
        }
    }

    # words that identify THIS app
    $mine = New-Object System.Collections.Generic.List[string]
    foreach ($t in @($App.Name, $App.RawName, $App.Publisher)) {
        if (-not $t) { continue }
        $n = WAM-Norm $t
        if ($n.Length -ge 4) { $mine.Add($n) }
        foreach ($w in ($t -split '[^A-Za-z0-9]+')) {
            if ($w.Length -ge 4) { $mine.Add($w.ToLower()) }
        }
    }
    if ($mine.Count -eq 0) { return }        # nothing identifiable - target nothing

    # 1. the folder the uninstaller registered, if it survived
    if ($App.InstallLocation -and (Test-Path -LiteralPath $App.InstallLocation) -and (WAM-Test-Removable $App.InstallLocation)) {
        $found.Add($App.InstallLocation.TrimEnd('\'))
    }

    # 2. folders named after the app or its publisher
    $skip = @('Microsoft','Common Files','WindowsApps','Packages','Temp','Windows','Windows NT',
              'WindowsPowerShell','PowerShell','Internet Explorer','Application Data','History',
              'INetCache','VirtualStore','Package Cache','SystemAppData','ModifiableWindowsApps')
    foreach ($root in (WAM-Removal-Roots)) {
        foreach ($dir in (Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            if ($skip -contains $dir.Name) { continue }
            $full = $dir.FullName.TrimEnd('\')
            if ($found -contains $full) { continue }
            if ($others.Contains($full)) { continue }          # another app installed there
            $dn = WAM-Norm $dir.Name
            if ($dn.Length -lt 4) { continue }

            $isMine = $false
            foreach ($m in $mine) {
                if ($dn -eq $m -or $dn.Contains($m) -or $m.Contains($dn)) { $isMine = $true; break }
            }
            if (-not $isMine) { continue }

            # if the same name also matches an app that is STILL installed, leave it alone
            $claimed = $false
            foreach ($o in $otherNorm) {
                if ($dn -eq $o -or $dn.Contains($o) -or $o.Contains($dn)) { $claimed = $true; break }
            }
            if ($claimed) { continue }
            if (-not (WAM-Test-Removable $full)) { continue }
            $found.Add($full)
        }
    }
    $found          # emit the items; callers wrap in @()
}

# Shortcuts anywhere in the Start Menu or on the Desktop that point into $Paths.
function WAM-Find-DeadLinks {
    param($Paths)
    $out = New-Object System.Collections.Generic.List[string]
    if (-not $Paths -or @($Paths).Count -eq 0) { return }
    $sh = $null
    try { $sh = New-Object -ComObject WScript.Shell } catch { return }
    $roots = @([Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('CommonPrograms'),
               [Environment]::GetFolderPath('Desktop'),  [Environment]::GetFolderPath('CommonDesktopDirectory')) |
             Where-Object { $_ -and (Test-Path $_) }
    foreach ($r in $roots) {
        foreach ($lnk in (Get-ChildItem -LiteralPath $r -Filter *.lnk -Recurse -ErrorAction SilentlyContinue)) {
            $t = ''
            try { $t = $sh.CreateShortcut($lnk.FullName).TargetPath } catch { continue }
            if (-not $t) { continue }
            foreach ($p in $Paths) {
                if ($t -like "$p\*" -or $t -eq $p) { $out.Add($lnk.FullName); break }
            }
        }
    }
    try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) } catch { }
    $out            # emit the items; callers wrap in @()
}

function WAM-Deep-Remove {
    param($App, $OtherApps, [string]$QuarantineDir, [bool]$Permanent = $false)
    $log = New-Object System.Collections.Generic.List[string]
    try {
        $folders = @(WAM-Find-Leftovers -App $App -OtherApps $OtherApps)
        $links   = @(WAM-Find-DeadLinks -Paths $folders)

        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        foreach ($f in $folders) {
            if (-not ($f -is [string]) -or -not $f) { continue }
            if (-not (Test-Path -LiteralPath $f)) { continue }
            if (-not (WAM-Test-Removable $f)) { $log.Add("skipped (outside a safe location): $f"); continue }
            $mb = WAM-FolderSize $f 4
            try {
                if ($Permanent) {
                    Remove-Item -LiteralPath $f -Recurse -Force -ErrorAction Stop
                    $log.Add("deleted folder ($mb MB): $f")
                } else {
                    $dest = Join-Path $QuarantineDir ("{0}__{1}" -f (Split-Path $f -Leaf), $stamp)
                    Move-Item -LiteralPath $f -Destination $dest -Force -ErrorAction Stop
                    $log.Add("moved to quarantine ($mb MB): $f")
                }
            } catch { $log.Add("could not remove $f - $($_.Exception.Message)") }
        }

        foreach ($l in $links) {
            if (-not ($l -is [string]) -or -not $l) { continue }
            try {
                $dest = Join-Path $QuarantineDir ("{0}__{1}.lnk" -f (Split-Path $l -LeafBase), $stamp)
                Move-Item -LiteralPath $l -Destination $dest -Force -ErrorAction Stop
                $log.Add("shortcut moved to quarantine: $l")
            } catch { $log.Add("could not move shortcut $l") }
        }

        # the Apps & Features entry, if the uninstaller left it behind
        if ($App.RegKey -and (Test-Path -LiteralPath $App.RegKey)) {
            try {
                $native = $App.RegKey -replace '^Microsoft\.PowerShell\.Core\\Registry::', ''
                $exp = Join-Path $QuarantineDir ("reg_{0}_{1}.reg" -f (WAM-Norm $App.Name), $stamp)
                & reg.exe export $native $exp /y 2>$null | Out-Null
                Remove-Item -LiteralPath $App.RegKey -Recurse -Force -ErrorAction Stop
                $log.Add("removed the leftover Apps & Features entry (backup: $(Split-Path $exp -Leaf))")
            } catch { }
        }

        if ($log.Count -eq 0) { return 'no leftover files found' }
        ($log -join ' | ')
    } catch {
        "leftover sweep failed: $($_.Exception.Message)"
    }
}
'@

# assemble + load the library into this session
$script:Lib = $script:Lib + "`r`n" + $script:Lib2 + "`r`n" + $script:Lib3 + "`r`n" + $script:Lib4 + "`r`n" + $script:Lib5 + "`r`n" + $script:Lib6 + "`r`n" + $script:Lib7 + "`r`n" + $script:Lib8 + "`r`n" + $script:Lib9
Invoke-Expression $script:Lib

# ============================================================================
#  USER INTERFACE
# ============================================================================
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Windows 11 App and System Manager" Height="820" Width="1320"
        WindowStartupLocation="CenterScreen" Background="#F5F6F8"
        FontFamily="Segoe UI" FontSize="12">
  <Window.Resources>
    <!-- ============ palette ============ -->
    <SolidColorBrush x:Key="Accent"      Color="#0F6CBD"/>
    <SolidColorBrush x:Key="AccentHover" Color="#115EA3"/>
    <SolidColorBrush x:Key="AccentLight" Color="#EFF6FC"/>
    <SolidColorBrush x:Key="Danger"      Color="#C42B1C"/>
    <SolidColorBrush x:Key="DangerHover" Color="#A22B1C"/>
    <SolidColorBrush x:Key="Surface"     Color="#FFFFFF"/>
    <SolidColorBrush x:Key="Canvas"      Color="#F5F6F8"/>
    <SolidColorBrush x:Key="Line"        Color="#E3E5E8"/>
    <SolidColorBrush x:Key="Ink"         Color="#1B1B1F"/>
    <SolidColorBrush x:Key="InkSoft"     Color="#5C5F66"/>
    <SolidColorBrush x:Key="Good"        Color="#0B6A0B"/>
    <SolidColorBrush x:Key="Warn"        Color="#9A6700"/>

    <!-- ============ buttons ============ -->
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
      <Setter Property="Background" Value="{StaticResource Surface}"/>
      <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="14,7"/>
      <Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="MinWidth" Value="88"/>
      <Setter Property="MinHeight" Value="32"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="SnapsToDevicePixels" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" CornerRadius="6"
                    Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"
                                Margin="{TemplateBinding Padding}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Opacity" Value="0.86"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Opacity" Value="0.70"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{StaticResource Accent}"/>
      <Setter Property="BorderBrush" Value="{StaticResource Accent}"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Danger" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{StaticResource Danger}"/>
      <Setter Property="BorderBrush" Value="{StaticResource Danger}"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="OnDark" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#2A2A2E"/>
      <Setter Property="BorderBrush" Value="#45454B"/>
      <Setter Property="Foreground" Value="#EDEDED"/>
    </Style>
    <Style x:Key="BigAction" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="MinWidth" Value="252"/>
      <Setter Property="MinHeight" Value="66"/>
      <Setter Property="FontSize" Value="14.5"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Margin" Value="0,0,12,12"/>
      <Setter Property="Background" Value="{StaticResource Accent}"/>
      <Setter Property="BorderBrush" Value="{StaticResource Accent}"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="HorizontalContentAlignment" Value="Left"/>
      <Setter Property="Padding" Value="18,10"/>
    </Style>

    <!-- ============ inputs ============ -->
    <Style TargetType="TextBox">
      <Setter Property="Padding" Value="8,5"/>
      <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Background" Value="{StaticResource Surface}"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="bd" CornerRadius="6"
                    Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}"
                            VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocusWithin" Value="True">
                <Setter TargetName="bd" Property="BorderBrush" Value="{StaticResource Accent}"/>
                <Setter TargetName="bd" Property="BorderThickness" Value="1.6"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ComboBox">
      <Setter Property="Padding" Value="8,5"/>
      <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
      <Setter Property="Background" Value="{StaticResource Surface}"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="MinHeight" Value="32"/>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Cursor" Value="Hand"/>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Foreground" Value="{StaticResource Accent}"/>
      <Setter Property="Background" Value="#E1E4E8"/>
      <Setter Property="BorderThickness" Value="0"/>
    </Style>

    <!-- ============ tabs: flat, icon, accent underline ============ -->
    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="{StaticResource InkSoft}"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="bd" Background="Transparent" Margin="0,0,2,0"
                    BorderThickness="0,0,0,2.6" BorderBrush="Transparent" CornerRadius="6,6,0,0">
              <StackPanel Orientation="Horizontal" Margin="12,8">
                <TextBlock x:Name="ic" Text="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}"
                           FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13"
                           Margin="0,0,7,0" VerticalAlignment="Center"
                           Foreground="{StaticResource InkSoft}"/>
                <ContentPresenter ContentSource="Header" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#ECEEF1"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{StaticResource Surface}"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="{StaticResource Accent}"/>
                <Setter TargetName="ic" Property="Foreground" Value="{StaticResource Accent}"/>
                <Setter Property="Foreground" Value="{StaticResource Ink}"/>
                <Setter Property="FontWeight" Value="SemiBold"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ============ tables ============ -->
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Background" Value="#F0F2F5"/>
      <Setter Property="Foreground" Value="{StaticResource InkSoft}"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="11.5"/>
      <Setter Property="Padding" Value="10,9"/>
      <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
      <Setter Property="BorderThickness" Value="0,0,1,1"/>
      <Setter Property="HorizontalContentAlignment" Value="Left"/>
    </Style>
    <Style TargetType="DataGridCell">
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="8,7"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Style.Triggers>
        <Trigger Property="IsSelected" Value="True">
          <Setter Property="Background" Value="{StaticResource AccentLight}"/>
          <Setter Property="Foreground" Value="{StaticResource Ink}"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="DataGrid">
      <Setter Property="AutoGenerateColumns" Value="False"/>
      <Setter Property="CanUserAddRows" Value="False"/>
      <Setter Property="IsReadOnly" Value="False"/>
      <Setter Property="GridLinesVisibility" Value="Horizontal"/>
      <Setter Property="HorizontalGridLinesBrush" Value="#EEF0F2"/>
      <Setter Property="RowHeaderWidth" Value="0"/>
      <Setter Property="Background" Value="{StaticResource Surface}"/>
      <Setter Property="AlternatingRowBackground" Value="#FBFCFD"/>
      <Setter Property="SelectionMode" Value="Extended"/>
      <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="RowHeight" Value="34"/>
      <Setter Property="ColumnHeaderHeight" Value="36"/>
      <Setter Property="VerticalGridLinesBrush" Value="Transparent"/>
    </Style>

    <Style x:Key="SafetyCell" TargetType="TextBlock">
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="FontSize" Value="11.5"/>
      <Setter Property="HorizontalAlignment" Value="Center"/>
      <Style.Triggers>
        <Trigger Property="Text" Value="Safe">    <Setter Property="Foreground" Value="{StaticResource Good}"/></Trigger>
        <Trigger Property="Text" Value="Careful"> <Setter Property="Foreground" Value="{StaticResource Warn}"/></Trigger>
        <Trigger Property="Text" Value="Risky">   <Setter Property="Foreground" Value="{StaticResource Danger}"/></Trigger>
      </Style.Triggers>
    </Style>

    <Style x:Key="PolicyRow" TargetType="DataGridRow">
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#F2F6FA"/></Trigger>
        <DataTrigger Binding="{Binding MakesManaged}" Value="True">
          <Setter Property="Background" Value="#FFF7E8"/>
          <Setter Property="ToolTip" Value="This one writes a Group Policy key - that is what makes Windows say the PC is managed by an organisation."/>
        </DataTrigger>
        <DataTrigger Binding="{Binding State}" Value="Applied">
          <Setter Property="Foreground" Value="{StaticResource Good}"/>
          <Setter Property="FontWeight" Value="SemiBold"/>
        </DataTrigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="RiskRow" TargetType="DataGridRow">
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#F2F6FA"/></Trigger>
        <DataTrigger Binding="{Binding IsProtected}" Value="True">
          <Setter Property="Background" Value="#FFF7E8"/>
          <Setter Property="ToolTip" Value="{Binding Risk}"/>
        </DataTrigger>
      </Style.Triggers>
    </Style>

    <!-- ============ containers ============ -->
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{StaticResource Surface}"/>
      <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="10"/>
      <Setter Property="Padding" Value="16"/>
      <Setter Property="Margin" Value="0,0,12,12"/>
    </Style>
    <Style x:Key="Hdr" TargetType="TextBlock">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="Glyph" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe Fluent Icons, Segoe MDL2 Assets"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
  </Window.Resources>

  <DockPanel>
    <!-- header -->
    <Border DockPanel.Dock="Top" Padding="18,13">
      <Border.Background>
        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
          <GradientStop Color="#16213A" Offset="0"/>
          <GradientStop Color="#1E3A5F" Offset="0.55"/>
          <GradientStop Color="#17335A" Offset="1"/>
        </LinearGradientBrush>
      </Border.Background>
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <StackPanel Orientation="Horizontal">
          <Border Background="#2C4F80" CornerRadius="9" Width="42" Height="42" Margin="0,0,13,0">
            <TextBlock Text="&#xE770;" Style="{StaticResource Glyph}" FontSize="21" Foreground="White"
                       HorizontalAlignment="Center"/>
          </Border>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Windows App and System Manager" FontSize="17.5" FontWeight="SemiBold" Style="{StaticResource Hdr}"/>
            <TextBlock x:Name="TxtSubtitle" Text="Starting up..." Foreground="#9DB4D0" FontSize="11.5" Margin="0,2,0,0"/>
          </StackPanel>
        </StackPanel>
        <StackPanel Grid.Column="1" Orientation="Horizontal">
          <CheckBox x:Name="ChkExpert" Content="Show advanced options" Foreground="#DCE7F3" VerticalAlignment="Center" Margin="0,0,18,0"
                    ToolTip="Off = beginner mode: risky options are hidden. On = everything is shown."/>
          <Button x:Name="BtnRestore" Content="Make a restore point" MinWidth="158" Style="{StaticResource OnDark}"/>
          <Button x:Name="BtnOpenData" Content="Backups and logs" MinWidth="140" Margin="0" Style="{StaticResource OnDark}"/>
        </StackPanel>
      </Grid>
    </Border>

    <!-- plain-English explanation of whatever row is selected -->
    <Border DockPanel.Dock="Bottom" Background="{StaticResource AccentLight}" BorderBrush="#CFE0F0" BorderThickness="0,1,0,1" Padding="16,10">
      <StackPanel Orientation="Horizontal">
        <TextBlock Text="&#xE946;" Style="{StaticResource Glyph}" FontSize="15" Foreground="{StaticResource Accent}"
                   Margin="0,1,11,0" VerticalAlignment="Top"/>
        <TextBlock x:Name="TxtExplain" TextWrapping="Wrap" Foreground="#333"
                   Text="Click any row in any list and a plain-English explanation of it appears here."/>
      </StackPanel>
    </Border>

    <!-- status bar -->
    <Border DockPanel.Dock="Bottom" Background="#ECEEF1" BorderBrush="{StaticResource Line}" BorderThickness="0,1,0,0" Padding="16,8">
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="260"/>
        </Grid.ColumnDefinitions>
        <TextBlock x:Name="TxtStatus" Text="Ready" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"
                   Foreground="{StaticResource Ink}" FontSize="12.5"/>
        <TextBlock x:Name="TxtPct" Grid.Column="1" Text="" VerticalAlignment="Center"
                   FontFamily="Consolas" FontWeight="Bold" Margin="10,0,10,0" Foreground="#0F6CBD"/>
        <Grid Grid.Column="2">
          <ProgressBar x:Name="Bar" Height="18" Minimum="0" Maximum="100" IsIndeterminate="False" Visibility="Hidden"/>
          <TextBlock x:Name="TxtBarLbl" Text="" HorizontalAlignment="Center" VerticalAlignment="Center" FontSize="10"/>
        </Grid>
      </Grid>
    </Border>

    <TabControl x:Name="Tabs" Margin="12,10,12,0" Background="{StaticResource Surface}" BorderBrush="{StaticResource Line}" BorderThickness="0,0,0,0" Padding="0">
      <TabControl.ItemsPanel>
        <ItemsPanelTemplate>
          <WrapPanel IsItemsHost="True"/>
        </ItemsPanelTemplate>
      </TabControl.ItemsPanel>

      <!-- ================= START HERE ================= -->
      <TabItem Tag="&#xE80F;" Header="  Start here  ">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
        <StackPanel Margin="18">
          <TextBlock Text="What would you like to do?" FontSize="21" FontWeight="SemiBold" Margin="0,0,0,4"/>
          <TextBlock TextWrapping="Wrap" Foreground="#555" Margin="0,0,0,16">
            Pick one. Each button only does the safe version of the job, and nothing is ever deleted or removed
            without showing you the list first and asking. If you want the detailed controls, use the other tabs along the top.
          </TextBlock>

          <WrapPanel>
            <Button x:Name="BtnQuickClean" Style="{StaticResource BigAction}">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="&#xE74D;" Style="{StaticResource Glyph}" FontSize="21" Margin="0,0,14,0"/>
                <TextBlock Text="Free up disk space" VerticalAlignment="Center" TextWrapping="Wrap"/>
              </StackPanel>
            </Button>
            <Button x:Name="BtnQuickUpdate" Style="{StaticResource BigAction}">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="&#xE777;" Style="{StaticResource Glyph}" FontSize="21" Margin="0,0,14,0"/>
                <TextBlock Text="Update my programs" VerticalAlignment="Center" TextWrapping="Wrap"/>
              </StackPanel>
            </Button>
            <Button x:Name="BtnQuickRam" Style="{StaticResource BigAction}">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="&#xEC4A;" Style="{StaticResource Glyph}" FontSize="21" Margin="0,0,14,0"/>
                <TextBlock Text="Make my PC feel faster" VerticalAlignment="Center" TextWrapping="Wrap"/>
              </StackPanel>
            </Button>
            <Button x:Name="BtnQuickCheck" Style="{StaticResource BigAction}">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="&#xE9D9;" Style="{StaticResource Glyph}" FontSize="21" Margin="0,0,14,0"/>
                <TextBlock Text="Check my PC is healthy" VerticalAlignment="Center" TextWrapping="Wrap"/>
              </StackPanel>
            </Button>
            <Button x:Name="BtnQuickApps" Style="{StaticResource BigAction}">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="&#xE71D;" Style="{StaticResource Glyph}" FontSize="21" Margin="0,0,14,0"/>
                <TextBlock Text="Show me what is installed" VerticalAlignment="Center" TextWrapping="Wrap"/>
              </StackPanel>
            </Button>
            <Button x:Name="BtnQuickPrivacy" Style="{StaticResource BigAction}">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="&#xE72E;" Style="{StaticResource Glyph}" FontSize="21" Margin="0,0,14,0"/>
                <TextBlock Text="Improve my privacy" VerticalAlignment="Center" TextWrapping="Wrap"/>
              </StackPanel>
            </Button>
            <Button x:Name="BtnQuickCli" Style="{StaticResource BigAction}">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="&#xE756;" Style="{StaticResource Glyph}" FontSize="21" Margin="0,0,14,0"/>
                <TextBlock Text="Tools I installed by typing" VerticalAlignment="Center" TextWrapping="Wrap"/>
              </StackPanel>
            </Button>
          </WrapPanel>

          <Border Background="#F2F7FC" BorderBrush="#CBDDF0" BorderThickness="1" Padding="14" Margin="0,12,10,0" CornerRadius="4">
            <StackPanel>
              <TextBlock Text="What each one does" FontWeight="SemiBold" Margin="0,0,0,8"/>
              <TextBlock TextWrapping="Wrap" Margin="0,0,0,5"><Run FontWeight="SemiBold" Text="Free up disk space "/><Run Text="- finds temporary files, caches and folders left behind by programs you have already uninstalled. Leftover folders are moved to a quarantine folder rather than deleted, so you can put them back."/></TextBlock>
              <TextBlock TextWrapping="Wrap" Margin="0,0,0,5"><Run FontWeight="SemiBold" Text="Update my programs "/><Run Text="- asks winget which of your installed programs have a newer version and offers to update them."/></TextBlock>
              <TextBlock TextWrapping="Wrap" Margin="0,0,0,5"><Run FontWeight="SemiBold" Text="Make my PC feel faster "/><Run Text="- frees the memory Windows is holding as cache and clears shader and system caches. Nothing is uninstalled. Safe to run any time."/></TextBlock>
              <TextBlock TextWrapping="Wrap" Margin="0,0,0,5"><Run FontWeight="SemiBold" Text="Check my PC is healthy "/><Run Text="- reads your disks, memory, battery and Windows state and writes a plain report. It only reads - it changes nothing."/></TextBlock>
              <TextBlock TextWrapping="Wrap" Margin="0,0,0,5"><Run FontWeight="SemiBold" Text="Show me what is installed "/><Run Text="- the full list of every program, Store app and command-line tool, with a Safe / Careful / Risky rating for each."/></TextBlock>
              <TextBlock TextWrapping="Wrap" Margin="0,0,0,5"><Run FontWeight="SemiBold" Text="Improve my privacy "/><Run Text="- shows what Windows shares about you and lets you turn pieces off. Every one tells you what stops working first."/></TextBlock>
              <TextBlock TextWrapping="Wrap"><Run FontWeight="SemiBold" Text="Tools I installed by typing "/><Run Text="- things installed from a terminal with winget, npm, pip and the like. Windows' own apps list never shows these, so they are easy to forget."/></TextBlock>
            </StackPanel>
          </Border>

          <Border Background="#FFF8E5" BorderBrush="#E8D08A" BorderThickness="1" Padding="14" Margin="0,12,10,0" CornerRadius="4">
            <StackPanel>
              <TextBlock Text="The colour code, used everywhere in this app" FontWeight="SemiBold" Margin="0,0,0,8"/>
              <TextBlock Margin="0,0,0,3"><Run Foreground="#0B6A0B" FontWeight="Bold" Text="Safe"/><Run Text="      - go ahead. Either nothing important is lost, or it can be undone."/></TextBlock>
              <TextBlock Margin="0,0,0,3"><Run Foreground="#9A6700" FontWeight="Bold" Text="Careful"/><Run Text="   - read the explanation first. Usually permanent, but nothing breaks."/></TextBlock>
              <TextBlock><Run Foreground="#C42B1C" FontWeight="Bold" Text="Risky"/><Run Text="     - this can break Windows or an app you use. You will be asked twice."/></TextBlock>
            </StackPanel>
          </Border>

          <TextBlock TextWrapping="Wrap" Margin="0,14,10,0" Foreground="#555">
            Beginner mode is on by default (top right). It hides the options that can break things. Turn it off when you want the full set.
            Everything this app changes is backed up first, inside the AppManager-Data folder next to the program.
          </TextBlock>
        </StackPanel>
        </ScrollViewer>
      </TabItem>

      <!-- ================= APPLICATIONS ================= -->
      <TabItem Tag="&#xE71D;" Header="  My apps  ">
        <DockPanel Margin="8">
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <StackPanel Orientation="Horizontal" Margin="0,0,0,6">
              <TextBlock Text="Search" VerticalAlignment="Center" Margin="0,0,6,0"/>
              <TextBox x:Name="TxtSearch" Width="260" Padding="4" Margin="0,0,12,0"/>
              <TextBlock Text="Show" VerticalAlignment="Center" Margin="0,0,6,0"/>
              <ComboBox x:Name="CmbSource" Width="190" SelectedIndex="0" Padding="4">
                <ComboBoxItem Content="Everything"/>
                <ComboBoxItem Content="Normal programs"/>
                <ComboBoxItem Content="Microsoft Store apps"/>
                <ComboBoxItem Content="Parts of Windows itself"/>
                <ComboBoxItem Content="Things you installed"/>
                <ComboBoxItem Content="Risky to remove"/>
                <ComboBoxItem Content="Optional Windows features"/>
                <ComboBoxItem Content="Command-line tools"/>
              </ComboBox>
              <CheckBox x:Name="ChkCli" Content="Terminal tools" IsChecked="True" VerticalAlignment="Center" Margin="12,0,0,0"
                        ToolTip="winget, Chocolatey, Scoop, npm, pip, .NET tools, PowerShell modules, Cargo, Go, WSL and loose PATH executables"/>
              <CheckBox x:Name="ChkFeatures" Content="Windows features (slow)" VerticalAlignment="Center" Margin="10,0,0,0"
                        ToolTip="Optional features and on-demand capabilities, read through DISM"/>
              <TextBlock x:Name="TxtCount" Text="" VerticalAlignment="Center" Margin="14,0,0,0" Foreground="#555"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal">
              <Button x:Name="BtnRefresh" Content="Show my apps" Style="{StaticResource Primary}" MinWidth="110"/>
              <Button x:Name="BtnSizes" Content="How much space?" MinWidth="120"/>
              <Button x:Name="BtnExport" Content="Save this list" MinWidth="100"/>
              <Button x:Name="BtnSelAll" Content="Tick all shown" MinWidth="110"/>
              <Button x:Name="BtnSelNone" Content="Untick all" MinWidth="115"/>
              <Separator Width="14" Background="Transparent"/>
              <Button x:Name="BtnUninstall" Content="Remove ticked apps" Style="{StaticResource Danger}" MinWidth="150"/>
              <CheckBox x:Name="ChkDeep" Content="Also delete their files" IsChecked="True" VerticalAlignment="Center" Margin="10,0,0,0"
                        ToolTip="After the uninstaller runs, find the folders and shortcuts it left behind and clear them out."/>
              <CheckBox x:Name="ChkPerm" Content="Delete for good (no undo)" VerticalAlignment="Center" Margin="10,0,0,0"
                        ToolTip="Off = leftovers are MOVED to the quarantine folder so you can put them back. On = deleted permanently."/>
            </StackPanel>
          </StackPanel>
          <DataGrid x:Name="GridApps" RowStyle="{StaticResource RiskRow}">
            <DataGrid.ContextMenu>
              <ContextMenu>
                <MenuItem x:Name="MnuDetails" Header="Details"/>
                <MenuItem x:Name="MnuFolder" Header="Open install folder"/>
                <MenuItem x:Name="MnuCopy" Header="Copy uninstall command"/>
                <MenuItem x:Name="MnuReg" Header="Show registry entry in Regedit"/>
              </ContextMenu>
            </DataGrid.ContextMenu>
            <DataGrid.Columns>
              <DataGridCheckBoxColumn Header="" Width="34" Binding="{Binding Selected, UpdateSourceTrigger=PropertyChanged}"/>
              <DataGridTextColumn Header="Safe?" Width="70" Binding="{Binding Safety}" IsReadOnly="True" ElementStyle="{StaticResource SafetyCell}"/>
              <DataGridTextColumn Header="Program" Width="2*" Binding="{Binding Name}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Version" Width="110" Binding="{Binding Version}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Publisher" Width="1.3*" Binding="{Binding Publisher}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Source" Width="130" Binding="{Binding Source}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Scope" Width="80" Binding="{Binding Scope}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Arch" Width="60" Binding="{Binding Arch}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Size MB" Width="80" Binding="{Binding SizeMB}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Installed" Width="90" Binding="{Binding Installed}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Installed with" Width="110" Binding="{Binding Manager}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Why that rating" Width="1.6*" Binding="{Binding Risk}" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
        </DockPanel>
      </TabItem>

      <!-- ================= COMMAND-LINE TOOLS ================= -->
      <TabItem Tag="&#xE756;" Header="  Command-line tools  ">
        <DockPanel Margin="8">
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <TextBlock TextWrapping="Wrap" Margin="0,0,0,8" Foreground="#444">
              Anything you installed by typing a command in a terminal rather than running a normal installer.
              These never appear in Windows' own "Apps &amp; features" list, so they are easy to forget about.
              The exact command that will be run to remove each one is shown in the last column - nothing hidden.
            </TextBlock>
            <StackPanel Orientation="Horizontal" Margin="0,0,0,6">
              <TextBlock Text="Search" VerticalAlignment="Center" Margin="0,0,6,0"/>
              <TextBox x:Name="TxtCliSearch" Width="220" Padding="4" Margin="0,0,12,0"/>
              <TextBlock Text="Installed with" VerticalAlignment="Center" Margin="0,0,6,0"/>
              <ComboBox x:Name="CmbCliMgr" Width="200" SelectedIndex="0" Padding="4">
                <ComboBoxItem Content="Everything"/>
                <ComboBoxItem Content="winget"/>
                <ComboBoxItem Content="Chocolatey"/>
                <ComboBoxItem Content="Scoop"/>
                <ComboBoxItem Content="npm global"/>
                <ComboBoxItem Content="Python (pip)"/>
                <ComboBoxItem Content="pipx"/>
                <ComboBoxItem Content=".NET tool"/>
                <ComboBoxItem Content="PowerShell module"/>
                <ComboBoxItem Content="Cargo (Rust)"/>
                <ComboBoxItem Content="Go binary"/>
                <ComboBoxItem Content="WSL distribution"/>
                <ComboBoxItem Content="PATH executable"/>
              </ComboBox>
              <TextBlock x:Name="TxtCliCount" Text="" VerticalAlignment="Center" Margin="14,0,0,0" Foreground="#555"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal">
              <Button x:Name="BtnCliScan" Content="Find command-line tools" Style="{StaticResource Primary}" MinWidth="180"/>
              <Button x:Name="BtnCliRemove" Content="Remove ticked tools" Style="{StaticResource Danger}" MinWidth="160"/>
              <Button x:Name="BtnCliAll" Content="Tick all shown" MinWidth="120"/>
              <Button x:Name="BtnCliNone" Content="Untick all" MinWidth="100"/>
              <Button x:Name="BtnCliCopy" Content="Copy the command" MinWidth="150"/>
              <CheckBox x:Name="ChkCliDeep" Content="Also delete their files" IsChecked="True" VerticalAlignment="Center" Margin="12,0,0,0"
                        ToolTip="After the tool is uninstalled, sweep up the folders it left behind."/>
            </StackPanel>
          </StackPanel>
          <DataGrid x:Name="GridCli" RowStyle="{StaticResource RiskRow}">
            <DataGrid.Columns>
              <DataGridCheckBoxColumn Header="" Width="34" Binding="{Binding Selected, UpdateSourceTrigger=PropertyChanged}"/>
              <DataGridTextColumn Header="Safe?" Width="70" Binding="{Binding Safety}" IsReadOnly="True" ElementStyle="{StaticResource SafetyCell}"/>
              <DataGridTextColumn Header="Tool" Width="1.5*" Binding="{Binding Name}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Version" Width="110" Binding="{Binding Version}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Installed with" Width="150" Binding="{Binding Source}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Size MB" Width="80" Binding="{Binding SizeMB}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Where it lives" Width="1.8*" Binding="{Binding InstallLocation}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Command that will run" Width="2*" Binding="{Binding UninstallString}" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
        </DockPanel>
      </TabItem>

      <!-- ================= UPDATES ================= -->
      <TabItem Tag="&#xE777;" Header="  Updates  ">
        <DockPanel Margin="8">
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <TextBlock Text="Update everything first, then remove what you do not want." FontWeight="SemiBold" Margin="0,0,0,6"/>
            <StackPanel Orientation="Horizontal">
              <Button x:Name="BtnCheckUpd" Content="Look for updates" Style="{StaticResource Primary}" MinWidth="140"/>
              <Button x:Name="BtnUpdSel" Content="Update ticked" MinWidth="130"/>
              <Button x:Name="BtnUpdAll" Content="Update everything" MinWidth="140"/>
              <Button x:Name="BtnStoreUpd" Content="Check Store apps" MinWidth="150"/>
              <Button x:Name="BtnWinUpd" Content="Open Windows Update" MinWidth="160"/>
              <Button x:Name="BtnUpdAllSel" Content="Select all" MinWidth="90"/>
              <Button x:Name="BtnUpdNone" Content="Clear" MinWidth="70"/>
            </StackPanel>
          </StackPanel>
          <Grid>
            <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="170"/></Grid.RowDefinitions>
            <DataGrid x:Name="GridUpd">
              <DataGrid.Columns>
                <DataGridCheckBoxColumn Header="" Width="34" Binding="{Binding Selected, UpdateSourceTrigger=PropertyChanged}"/>
                <DataGridTextColumn Header="Application" Width="2*" Binding="{Binding Name}" IsReadOnly="True"/>
                <DataGridTextColumn Header="Package id" Width="1.4*" Binding="{Binding Id}" IsReadOnly="True"/>
                <DataGridTextColumn Header="Installed" Width="140" Binding="{Binding Current}" IsReadOnly="True"/>
                <DataGridTextColumn Header="Available" Width="140" Binding="{Binding Available}" IsReadOnly="True"/>
                <DataGridTextColumn Header="Source" Width="90" Binding="{Binding Source}" IsReadOnly="True"/>
              </DataGrid.Columns>
            </DataGrid>
            <TextBox x:Name="TxtUpdLog" Grid.Row="1" Margin="0,8,0,0" IsReadOnly="True"
                     FontFamily="Consolas" FontSize="11" VerticalScrollBarVisibility="Auto"
                     TextWrapping="NoWrap" HorizontalScrollBarVisibility="Auto" Background="#1E1E1E" Foreground="#D4D4D4"/>
          </Grid>
        </DockPanel>
      </TabItem>

      <!-- ================= STARTUP + SERVICES ================= -->
      <TabItem Tag="&#xE945;" Header="  Starts with Windows  ">
        <DockPanel Margin="8">
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <StackPanel Orientation="Horizontal" Margin="0,0,0,6">
              <TextBlock Text="Search" VerticalAlignment="Center" Margin="0,0,6,0"/>
              <TextBox x:Name="TxtSearchSvc" Width="240" Padding="4" Margin="0,0,12,0"/>
              <ComboBox x:Name="CmbKind" Width="200" SelectedIndex="0" Padding="4">
                <ComboBoxItem Content="Everything"/>
                <ComboBoxItem Content="Programs that start with Windows"/>
                <ComboBoxItem Content="Background services"/>
                <ComboBoxItem Content="Scheduled jobs"/>
                <ComboBoxItem Content="Services running right now"/>
                <ComboBoxItem Content="Not made by Microsoft"/>
              </ComboBox>
            </StackPanel>
            <StackPanel Orientation="Horizontal">
              <Button x:Name="BtnScanSvc" Content="Show what starts up" Style="{StaticResource Primary}" MinWidth="90"/>
              <Button x:Name="BtnDisable" Content="Stop ticked from starting" Style="{StaticResource Danger}" MinWidth="140"/>
              <Button x:Name="BtnEnable" Content="Let ticked start again" MinWidth="130"/>
              <Button x:Name="BtnSvcAll" Content="Tick all shown" MinWidth="130"/>
              <Button x:Name="BtnSvcNone" Content="Clear" MinWidth="70"/>
              <TextBlock Text="Yellow rows are Windows-critical. You can still change them - you will be asked twice."
                         VerticalAlignment="Center" Margin="12,0,0,0" Foreground="#8A5A00"/>
            </StackPanel>
          </StackPanel>
          <DataGrid x:Name="GridSvc" RowStyle="{StaticResource RiskRow}">
            <DataGrid.Columns>
              <DataGridCheckBoxColumn Header="" Width="34" Binding="{Binding Selected, UpdateSourceTrigger=PropertyChanged}"/>
              <DataGridTextColumn Header="Safe?" Width="70" Binding="{Binding Safety}" IsReadOnly="True" ElementStyle="{StaticResource SafetyCell}"/>
              <DataGridTextColumn Header="Type" Width="140" Binding="{Binding Kind}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Name" Width="1.6*" Binding="{Binding Name}" IsReadOnly="True"/>
              <DataGridTextColumn Header="State" Width="90" Binding="{Binding State}" IsReadOnly="True"/>
              <DataGridTextColumn Header="When" Width="100" Binding="{Binding StartMode}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Command" Width="2*" Binding="{Binding Command}" IsReadOnly="True"/>
              <DataGridTextColumn Header="What we suggest" Width="1.4*" Binding="{Binding Advice}" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
        </DockPanel>
      </TabItem>

      <!-- ================= HEALTH ================= -->
      <TabItem Tag="&#xE9D9;" Header="  Health check  ">
        <DockPanel Margin="8">
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,8">
            <Button x:Name="BtnHealth" Content="Check my PC" Style="{StaticResource Primary}" MinWidth="130"/>
            <Button x:Name="BtnSfc" Content="Repair Windows files" MinWidth="180"/>
            <Button x:Name="BtnDism" Content="Deeper Windows repair" MinWidth="165"/>
            <Button x:Name="BtnChkdsk" Content="Check my disk on restart" MinWidth="155"/>
            <Button x:Name="BtnSaveHealth" Content="Save this report" MinWidth="110"/>
          </StackPanel>
          <TextBox x:Name="TxtHealth" IsReadOnly="True" FontFamily="Consolas" FontSize="12"
                   VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                   TextWrapping="NoWrap" Background="#1E1E1E" Foreground="#D4D4D4" Padding="10"/>
        </DockPanel>
      </TabItem>

      <!-- ================= HARDWARE ================= -->
      <TabItem Tag="&#xE977;" Header="  My PC  ">
        <DockPanel Margin="8">
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <StackPanel Orientation="Horizontal" Margin="0,0,0,8">
              <Button x:Name="BtnHw" Content="Show my hardware" Style="{StaticResource Primary}" MinWidth="130"/>
              <Button x:Name="BtnHwSave" Content="Save report" MinWidth="110"/>
              <Button x:Name="BtnDevMgr" Content="Device Manager" MinWidth="130"/>
              <CheckBox x:Name="ChkLive" Content="Live monitor" VerticalAlignment="Center" Margin="14,0,0,0"/>
            </StackPanel>
            <Border Background="#F7F7F7" BorderBrush="#DDD" BorderThickness="1" Padding="10" CornerRadius="3">
              <Grid>
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/><ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="*"/><ColumnDefinition Width="1.6*"/>
                </Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0" Margin="0,0,14,0">
                  <TextBlock Text="Processor" FontWeight="SemiBold"/>
                  <ProgressBar x:Name="MtrCpu" Height="14" Minimum="0" Maximum="100" Margin="0,4,0,2"/>
                  <TextBlock x:Name="LblCpu" Text="idle" FontFamily="Consolas" FontSize="11"/>
                </StackPanel>
                <StackPanel Grid.Column="1" Margin="0,0,14,0">
                  <TextBlock Text="Memory" FontWeight="SemiBold"/>
                  <ProgressBar x:Name="MtrRam" Height="14" Minimum="0" Maximum="100" Margin="0,4,0,2"/>
                  <TextBlock x:Name="LblRam" Text="idle" FontFamily="Consolas" FontSize="11"/>
                </StackPanel>
                <StackPanel Grid.Column="2" Margin="0,0,14,0">
                  <TextBlock Text="Disk activity" FontWeight="SemiBold"/>
                  <ProgressBar x:Name="MtrDisk" Height="14" Minimum="0" Maximum="100" Margin="0,4,0,2"/>
                  <TextBlock x:Name="LblDisk" Text="idle" FontFamily="Consolas" FontSize="11"/>
                </StackPanel>
                <StackPanel Grid.Column="3">
                  <TextBlock Text="Heaviest processes" FontWeight="SemiBold"/>
                  <TextBlock x:Name="LblProcs" Text="tick Live monitor to start" FontFamily="Consolas" FontSize="11" Margin="0,4,0,0"/>
                </StackPanel>
              </Grid>
            </Border>
          </StackPanel>
          <TextBox x:Name="TxtHw" IsReadOnly="True" FontFamily="Consolas" FontSize="12" Margin="0,8,0,0"
                   VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                   TextWrapping="NoWrap" Background="#1E1E1E" Foreground="#D4D4D4" Padding="10"/>
        </DockPanel>
      </TabItem>

      <!-- ================= PRIVACY AND TWEAKS ================= -->
      <TabItem Tag="&#xE72E;" Header="  Privacy  ">
        <DockPanel Margin="8">
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <TextBlock TextWrapping="Wrap" Margin="0,0,0,8" Foreground="#444">
              Every row says what it changes and what stops working if you apply it. Rows shaded amber write a Group Policy key -
              that is the thing that makes Windows report "managed by your organisation", so if you want that banner gone, use the
              PC ownership tab afterwards or leave those rows unticked. Every change is exported to a .reg file before it is made,
              and Revert puts the Windows default back.
            </TextBlock>
            <StackPanel Orientation="Horizontal" Margin="0,0,0,6">
              <TextBlock Text="Search" VerticalAlignment="Center" Margin="0,0,6,0"/>
              <TextBox x:Name="TxtTweakSearch" Width="220" Padding="4" Margin="0,0,12,0"/>
              <ComboBox x:Name="CmbTweakCat" Width="200" SelectedIndex="0" Padding="4">
                <ComboBoxItem Content="Everything"/>
                <ComboBoxItem Content="Data sent to Microsoft"/>
                <ComboBoxItem Content="Ads and suggestions"/>
                <ComboBoxItem Content="Search"/>
                <ComboBoxItem Content="Activity and history"/>
                <ComboBoxItem Content="Location"/>
                <ComboBoxItem Content="Copilot and AI"/>
                <ComboBoxItem Content="Network"/>
                <ComboBoxItem Content="App permissions"/>
                <ComboBoxItem Content="Browsers"/>
                <ComboBoxItem Content="Account sync"/>
                <ComboBoxItem Content="Not yet applied"/>
              </ComboBox>
              <TextBlock x:Name="TxtTweakCount" Text="" VerticalAlignment="Center" Margin="14,0,0,0" Foreground="#555"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal">
              <Button x:Name="BtnTweakScan" Content="Show my privacy settings" Style="{StaticResource Primary}" MinWidth="165"/>
              <Button x:Name="BtnTweakApply" Content="Make these changes" Style="{StaticResource Danger}" MinWidth="130"/>
              <Button x:Name="BtnTweakRevert" Content="Put back to normal" MinWidth="130"/>
              <Button x:Name="BtnTweakAll" Content="Select all shown" MinWidth="130"/>
              <Button x:Name="BtnTweakNoPol" Content="Tick only the no-banner ones" MinWidth="165"/>
              <Button x:Name="BtnTweakNone" Content="Clear" MinWidth="70"/>
            </StackPanel>
          </StackPanel>
          <DataGrid x:Name="GridTweak" RowStyle="{StaticResource PolicyRow}">
            <DataGrid.Columns>
              <DataGridCheckBoxColumn Header="" Width="34" Binding="{Binding Selected, UpdateSourceTrigger=PropertyChanged}"/>
              <DataGridTextColumn Header="Safe?" Width="70" Binding="{Binding Safety}" IsReadOnly="True" ElementStyle="{StaticResource SafetyCell}"/>
              <DataGridTextColumn Header="Area" Width="110" Binding="{Binding Category}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Tweak" Width="1.6*" Binding="{Binding Name}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Right now" Width="100" Binding="{Binding State}" IsReadOnly="True"/>
              <DataGridTextColumn Header="What it changes" Width="1.4*" Binding="{Binding Detail}" IsReadOnly="True"/>
              <DataGridTextColumn Header="What you lose if you apply it" Width="3*" Binding="{Binding Effect}" IsReadOnly="True">
                <DataGridTextColumn.ElementStyle>
                  <Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style>
                </DataGridTextColumn.ElementStyle>
              </DataGridTextColumn>
              <DataGridTextColumn Header="Result" Width="1.2*" Binding="{Binding Result}" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
        </DockPanel>
      </TabItem>

      <!-- ================= PC OWNERSHIP ================= -->
      <TabItem Tag="&#xE7EF;" Header="  &quot;Managed by your organisation&quot;  ">
        <DockPanel Margin="8">
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <TextBlock Text="&quot;Some settings are managed by your organisation&quot;" FontSize="15" FontWeight="SemiBold"/>
            <TextBlock TextWrapping="Wrap" Margin="0,4,0,8" Foreground="#444">
              Windows shows that message whenever it finds policy configuration. There are three completely different causes and
              only one of them is fixable from here: a real domain or Entra ID join, a mobile-device-management enrolment, or
              leftover policy registry keys from a debloat script, an old antivirus or a removed browser extension.
              Diagnose first - it tells you which of the three you actually have.
            </TextBlock>
            <StackPanel Orientation="Horizontal">
              <Button x:Name="BtnOrgDiag" Content="Find out why" Style="{StaticResource Primary}" MinWidth="120"/>
              <Button x:Name="BtnOrgClear" Content="Remove the leftovers" Style="{StaticResource Danger}" MinWidth="180"/>
              <Button x:Name="BtnOrgBackup" Content="Open the backup folder" MinWidth="160"/>
              <Button x:Name="BtnOrgWork" Content="Open Windows account settings" MinWidth="205"/>
              <CheckBox x:Name="ChkOrgBrowsers" Content="Include browser policies" IsChecked="True" VerticalAlignment="Center" Margin="12,0,0,0"
                        ToolTip="Also clears Edge/Chrome policy keys, which cause the managed banner inside the browser itself."/>
            </StackPanel>
          </StackPanel>
          <TextBox x:Name="TxtOrg" IsReadOnly="True" FontFamily="Consolas" FontSize="12"
                   VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                   TextWrapping="NoWrap" Background="#1E1E1E" Foreground="#D4D4D4" Padding="10"/>
        </DockPanel>
      </TabItem>

      <!-- ================= CACHE AND RAM ================= -->
      <TabItem Tag="&#xEC4A;" Header="  Speed up  ">
        <DockPanel Margin="8">
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <Border Background="#101820" Padding="12" CornerRadius="3" Margin="0,0,0,8">
              <Grid>
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="1.3*"/><ColumnDefinition Width="1.3*"/><ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0" Margin="0,0,18,0">
                  <TextBlock Text="Memory in use" Foreground="#9FB3C8" FontSize="11"/>
                  <ProgressBar x:Name="MtrMemUse" Height="18" Minimum="0" Maximum="100" Margin="0,4,0,3"/>
                  <TextBlock x:Name="LblMemUse" Text="-" Foreground="White" FontFamily="Consolas" FontSize="12"/>
                </StackPanel>
                <StackPanel Grid.Column="1" Margin="0,0,18,0">
                  <TextBlock Text="Cached / standby (this is what gets freed)" Foreground="#9FB3C8" FontSize="11"/>
                  <ProgressBar x:Name="MtrMemCache" Height="18" Minimum="0" Maximum="100" Margin="0,4,0,3" Foreground="#F2A93B"/>
                  <TextBlock x:Name="LblMemCache" Text="-" Foreground="White" FontFamily="Consolas" FontSize="12"/>
                </StackPanel>
                <StackPanel Grid.Column="2" VerticalAlignment="Center">
                  <Button x:Name="BtnMemNow" Content="FREE UP MEMORY NOW" Style="{StaticResource Danger}" MinWidth="170" Padding="14,10" FontSize="13"/>
                  <Button x:Name="BtnMemRefresh" Content="Refresh the numbers" MinWidth="170" Margin="0,6,0,0"/>
                </StackPanel>
              </Grid>
            </Border>
            <TextBlock TextWrapping="Wrap" Margin="0,0,0,6" Foreground="#444">
              CPU L1/L2/L3 cache is on the processor die and the hardware flushes it constantly - there is nothing there for software to clear.
              Everything that genuinely can be cleared is listed below: the standby list Task Manager calls "cached", process working sets, the
              file system cache, every GPU shader cache on disk, and the OS caches.
            </TextBlock>
            <StackPanel Orientation="Horizontal">
              <Button x:Name="BtnCacheScan" Content="Find caches" Style="{StaticResource Primary}" MinWidth="140"/>
              <Button x:Name="BtnCacheRun" Content="Delete ticked items" Style="{StaticResource Danger}" MinWidth="130"/>
              <Button x:Name="BtnCacheAll" Content="Tick everything" MinWidth="140"/>
              <Button x:Name="BtnCacheSafe" Content="Tick only the safe ones" MinWidth="140"/>
              <Button x:Name="BtnCacheNone" Content="Clear" MinWidth="70"/>
            </StackPanel>
          </StackPanel>
          <Grid>
            <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="150"/></Grid.RowDefinitions>
            <DataGrid x:Name="GridCache">
              <DataGrid.Columns>
                <DataGridCheckBoxColumn Header="" Width="34" Binding="{Binding Selected, UpdateSourceTrigger=PropertyChanged}"/>
                <DataGridTextColumn Header="Safe?" Width="70" Binding="{Binding Safety}" IsReadOnly="True" ElementStyle="{StaticResource SafetyCell}"/>
                <DataGridTextColumn Header="What" Width="1.7*" Binding="{Binding Name}" IsReadOnly="True"/>
                <DataGridTextColumn Header="Size MB" Width="85" Binding="{Binding SizeMB}" IsReadOnly="True"/>
                <DataGridTextColumn Header="Details" Width="2*" Binding="{Binding Detail}" IsReadOnly="True"/>
                <DataGridTextColumn Header="What happens" Width="1.7*" Binding="{Binding Impact}" IsReadOnly="True"/>
                <DataGridTextColumn Header="Result" Width="1.5*" Binding="{Binding Result}" IsReadOnly="True"/>
              </DataGrid.Columns>
            </DataGrid>
            <TextBox x:Name="TxtCacheLog" Grid.Row="1" Margin="0,8,0,0" IsReadOnly="True"
                     FontFamily="Consolas" FontSize="11" VerticalScrollBarVisibility="Auto"
                     TextWrapping="NoWrap" HorizontalScrollBarVisibility="Auto" Background="#1E1E1E" Foreground="#D4D4D4"/>
          </Grid>
        </DockPanel>
      </TabItem>

      <!-- ================= CLEANUP ================= -->
      <TabItem Tag="&#xE74D;" Header="  Free up space  ">
        <DockPanel Margin="8">
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
            <TextBlock x:Name="TxtCleanSum" Text="Scan to find junk files and folders left behind by uninstalled apps."
                       FontWeight="SemiBold" Margin="0,0,0,6"/>
            <StackPanel Orientation="Horizontal">
              <Button x:Name="BtnScanClean" Content="Find junk and leftovers" Style="{StaticResource Primary}" MinWidth="200"/>
              <Button x:Name="BtnBigFiles" Content="Find really big files" MinWidth="170"/>
              <Button x:Name="BtnCleanRun" Content="Clear ticked" Style="{StaticResource Danger}" MinWidth="130"/>
              <Button x:Name="BtnCleanAll" Content="Tick everything" MinWidth="140"/>
              <Button x:Name="BtnCleanSafe" Content="Select safe only" MinWidth="140"/>
              <Button x:Name="BtnCleanNone" Content="Clear" MinWidth="70"/>
              <Button x:Name="BtnOpenQuar" Content="Open the quarantine folder" MinWidth="140"/>
            </StackPanel>
          </StackPanel>
          <DataGrid x:Name="GridClean">
            <DataGrid.Columns>
              <DataGridCheckBoxColumn Header="" Width="34" Binding="{Binding Selected, UpdateSourceTrigger=PropertyChanged}"/>
              <DataGridTextColumn Header="Safe?" Width="70" Binding="{Binding Safety}" IsReadOnly="True" ElementStyle="{StaticResource SafetyCell}"/>
              <DataGridTextColumn Header="Kind of file" Width="180" Binding="{Binding Category}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Name" Width="1.4*" Binding="{Binding Name}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Size MB" Width="90" Binding="{Binding SizeMB}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Modified" Width="95" Binding="{Binding LastWrite}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Why it is here" Width="2*" Binding="{Binding Reason}" IsReadOnly="True"/>
              <DataGridTextColumn Header="What will happen" Width="170" Binding="{Binding Action}" IsReadOnly="True"/>
              <DataGridTextColumn Header="Path" Width="2*" Binding="{Binding Path}" IsReadOnly="True"/>
            </DataGrid.Columns>
          </DataGrid>
        </DockPanel>
      </TabItem>
    </TabControl>
  </DockPanel>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$win    = [Windows.Markup.XamlReader]::Load($reader)

# bind every named control to a variable of the same name
foreach ($n in ($xaml.SelectNodes("//*[@*[local-name()='Name']]"))) {
    $nm = $n.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
    if ($nm) { Set-Variable -Name $nm -Value $win.FindName($nm) -Scope Script }
}

# a 1366x768 laptop is smaller than the design size - never open off-screen
try {
    $wa = [System.Windows.SystemParameters]::WorkArea
    if ($win.Height -gt $wa.Height) { $win.Height = [math]::Max(620.0, [double]($wa.Height - 40)) }
    if ($win.Width  -gt $wa.Width)  { $win.Width  = [math]::Max(900.0, [double]($wa.Width  - 40)) }
    $win.MinHeight = 560; $win.MinWidth = 860
} catch { }

$win.Title = "Windows 11 App and System Manager  -  $env:COMPUTERNAME" +
             $(if ($script:IsAdmin) { '  [Administrator]' } else { '  [LIMITED - not elevated]' })

# ------------------------------------------------------------ collections
$script:AppsCol  = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:UpdCol   = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:SvcCol   = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:CleanCol = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$GridApps.ItemsSource  = $script:AppsCol
$GridUpd.ItemsSource   = $script:UpdCol
$GridSvc.ItemsSource   = $script:SvcCol
$GridClean.ItemsSource = $script:CleanCol
$script:CleanView = [Windows.Data.CollectionViewSource]::GetDefaultView($script:CleanCol)
$script:CleanView.Filter = [Predicate[object]] { param($o) if (-not $script:Expert -and $o.Safety -eq 'Risky') { return $false }; $true }
$script:AppsView = [Windows.Data.CollectionViewSource]::GetDefaultView($script:AppsCol)
$script:SvcView  = [Windows.Data.CollectionViewSource]::GetDefaultView($script:SvcCol)

function Flatten($r) {
    # Emits the items individually. Deliberately NOT ",$l" - with the comma the list
    # survives as a single pipeline object, and @(Flatten $r) then yields one element
    # that is the list itself rather than the rows inside it.
    $l = New-Object System.Collections.Generic.List[object]
    foreach ($x in @($r)) {
        if ($null -eq $x) { continue }
        if ($x -is [string] -or $x -isnot [System.Collections.IEnumerable]) { $l.Add($x) }
        else { foreach ($y in $x) { if ($null -ne $y) { $l.Add($y) } } }
    }
    $l
}
function Say([string]$m) { $TxtStatus.Text = $m; Write-Log $m }
function Ask([string]$m, [string]$t = 'Confirm', [string]$icon = 'Question') {
    [Windows.MessageBox]::Show($win, $m, $t, 'YesNo', $icon) -eq 'Yes'
}
function Tell([string]$m, [string]$t = 'Windows 11 App Manager', [string]$icon = 'Information') {
    [Windows.MessageBox]::Show($win, $m, $t, 'OK', $icon) | Out-Null
}

# ------------------------------------------------------- background runner
$script:Pool = [runspacefactory]::CreateRunspacePool(1, 2)
$script:Pool.Open()
$script:Live = $null
$script:Poll = New-Object System.Windows.Threading.DispatcherTimer
$script:Poll.Interval = [TimeSpan]::FromMilliseconds(150)

# Progress channel: a synchronized hashtable the background runspace writes into and the
# UI timer reads. Nothing else crosses the thread boundary while a job is running.
$script:Prog  = [hashtable]::Synchronized(@{ Done = 0; Total = 0; Text = '' })
$script:Watch = New-Object Diagnostics.Stopwatch

function Reset-Progress([string]$msg) {
    $script:Prog['Done'] = 0; $script:Prog['Total'] = 0; $script:Prog['Text'] = $msg
    $script:Watch.Restart()
}

function Set-Busy([string]$msg, [bool]$busy) {
    $Tabs.IsEnabled = -not $busy
    $Bar.IsIndeterminate = $busy
    $Bar.Value = 0
    $Bar.Visibility = if ($busy) { 'Visible' } else { 'Hidden' }
    if (-not $busy) { $TxtPct.Text = ''; $TxtBarLbl.Text = ''; $script:Watch.Stop() }
    Say $msg
}

function Format-Span([TimeSpan]$t) {
    if ($t.TotalHours -ge 1) { return ('{0:h\:mm\:ss}' -f $t) }
    '{0:mm\:ss}' -f $t
}

function Update-Progress {
    $d = [int]$script:Prog['Done']; $t = [int]$script:Prog['Total']
    $txt = [string]$script:Prog['Text']
    $el = $script:Watch.Elapsed
    if ($t -gt 0) {
        $pct = [math]::Min(100, [math]::Round(($d * 100.0) / $t))
        $Bar.IsIndeterminate = $false
        $Bar.Value = $pct
        $TxtPct.Text = "$pct%"
        $TxtBarLbl.Text = "$d / $t"
        $eta = ''
        if ($d -gt 2 -and $d -lt $t -and $el.TotalSeconds -gt 1) {
            $left = [TimeSpan]::FromSeconds((($el.TotalSeconds / $d) * ($t - $d)))
            $eta = "  -  about $(Format-Span $left) left"
        }
        $TxtStatus.Text = "$txt   [elapsed $(Format-Span $el)$eta]"
    } else {
        $Bar.IsIndeterminate = $true
        $TxtPct.Text = ''
        $TxtBarLbl.Text = ''
        $TxtStatus.Text = "$txt   [elapsed $(Format-Span $el)]"
    }
}

function Start-Work {
    param([string]$Body, [hashtable]$JobArgs, [scriptblock]$OnDone, [string]$Status = 'Working...')
    if ($script:Live) { Tell 'Another operation is still running. Let it finish first.' ; return }

    # The param block has to be the FIRST thing in the assembled script, ahead of the
    # injected library, or PowerShell parses 'param(...)' as a command and blows up.
    if (-not $JobArgs) { $JobArgs = @{} }
    $JobArgs['Prog'] = $script:Prog          # every job can call WAM-P to report progress
    $plist = '$' + (@($JobArgs.Keys) -join ', $')
    $full = "param($plist)`r`n" + $script:Lib + "`r`n" + $Body

    $perr = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($full, [ref]$null, [ref]$perr)
    if ($perr -and $perr.Count -gt 0) {
        $m = ($perr | Select-Object -First 3 | ForEach-Object { "line $($_.Extent.StartLineNumber): $($_.Message)" }) -join "`r`n"
        Write-Log "Job script failed to parse: $m" 'ERROR'
        Tell "Internal error - the background script did not compile:`r`n`r`n$m" 'Error' 'Error'
        return
    }

    Reset-Progress $Status
    Set-Busy $Status $true
    Update-Progress
    $ps = [powershell]::Create()
    $ps.RunspacePool = $script:Pool
    [void]$ps.AddScript($full)
    if ($JobArgs) { foreach ($k in $JobArgs.Keys) { [void]$ps.AddParameter($k, $JobArgs[$k]) } }
    $script:Live = @{ PS = $ps; Handle = $ps.BeginInvoke(); Done = $OnDone }
    $script:Poll.Start()
}

$script:Poll.Add_Tick({
    if (-not $script:Live) { $script:Poll.Stop(); return }
    if (-not $script:Live.Handle.IsCompleted) { Update-Progress; return }
    $script:Poll.Stop()
    $job = $script:Live; $script:Live = $null
    $res = $null; $err = $null
    try { $res = $job.PS.EndInvoke($job.Handle) } catch { $err = $_.Exception.Message }
    if ($job.PS.Streams.Error.Count -gt 0 -and -not $err) {
        Write-Log ("Background errors: " + (($job.PS.Streams.Error | ForEach-Object { $_.ToString() }) -join ' | ')) 'WARN'
    }
    try { $job.PS.Dispose() } catch { }
    $took = Format-Span $script:Watch.Elapsed
    Set-Busy "Ready  -  last operation took $took" $false
    if ($err) { Write-Log "Job failed: $err" 'ERROR'; Tell "That operation failed:`r`n`r`n$err" 'Error' 'Error'; return }
    try { & $job.Done $res } catch { Write-Log "Handler failed: $($_.Exception.Message)" 'ERROR'; Tell $_.Exception.Message 'Error' 'Error' }
})

# ============================================================ APPLICATIONS
function Update-AppFilter {
    $script:FQ = $TxtSearch.Text.Trim()
    $script:FMode = if ($CmbSource.SelectedItem) { [string]$CmbSource.SelectedItem.Content } else { 'Everything' }
    $script:AppsView.Filter = [Predicate[object]] {
        param($o)
        if (-not $script:Expert -and $o.Safety -eq 'Risky') { return $false }   # beginner mode
        $q = $script:FQ
        if ($q -and -not (
              ($o.Name -and $o.Name -like "*$q*") -or
              ($o.Publisher -and $o.Publisher -like "*$q*"))) { return $false }
        switch ($script:FMode) {
            'Normal programs'        { return ($o.Source -eq 'Desktop') }
            'Microsoft Store apps'       { return ($o.Source -like 'Store*') }
            'Parts of Windows itself'    { return [bool]$o.IsSystem }
            'Things you installed'          { return (-not $o.IsSystem) }
            'Risky to remove'              { return [bool]$o.IsProtected }
            'Optional Windows features' { return ($o.Source -like 'Windows *') }
            'Command-line tools' { return [bool]$o.Manager }
            default                        { return $true }
        }
    }
    $script:AppsView.Refresh()
    $shown = @($script:AppsView).Count
    $TxtCount.Text = "$shown shown of $($script:AppsCol.Count) installed"
}

function Refresh-Grid($g) {
    try { [void]$g.CommitEdit(); [void]$g.CommitEdit() } catch { }
    try { $g.Items.Refresh() } catch { }
}

function Load-Apps {
    $feat = [bool]$ChkFeatures.IsChecked
    $cli  = [bool]$ChkCli.IsChecked
    $msg = 'Reading every installed app (registry, MSI, Store, provisioned)...'
    if ($cli)  { $msg = 'Reading every installed app and every command-line package manager...' }
    if ($feat) { $msg = 'Full sweep: apps, terminal tools, and Windows features through DISM - this takes a minute...' }
    Start-Work -Body 'WAM-Get-Apps -IncludeFeatures $Feat -IncludeCli $Cli' -JobArgs @{ Feat = $feat; Cli = $cli } -Status $msg -OnDone {
        param($r)
        $script:AppsCol.Clear()
        foreach ($a in (Flatten $r)) { $script:AppsCol.Add($a) }
        $d = @($script:AppsCol | Where-Object { $_.Source -eq 'Desktop' }).Count
        $s = @($script:AppsCol | Where-Object { $_.Source -like 'Store*' }).Count
        $w = @($script:AppsCol | Where-Object { $_.Source -like 'Windows *' }).Count
        $t = @($script:AppsCol | Where-Object { $_.Manager }).Count
        $y = @($script:AppsCol | Where-Object { $_.IsSystem }).Count
        $extra = ''
        if ($t) { $extra += ", $t terminal / CLI tools" }
        if ($w) { $extra += ", $w Windows features" }
        $TxtSubtitle.Text = "$($script:AppsCol.Count) items  -  $d desktop programs, $s Store/MSIX packages$extra, $y flagged as Windows system components"
        Update-AppFilter
        Say "Found $($script:AppsCol.Count) installed items."
        if ($script:AfterApps) { $next = $script:AfterApps; $script:AfterApps = $null; & $next }
    }
}

$BtnRefresh.Add_Click({ Load-Apps })
$TxtSearch.Add_TextChanged({ Update-AppFilter })
$CmbSource.Add_SelectionChanged({ Update-AppFilter })
$ChkFeatures.Add_Click({ Load-Apps })
$ChkCli.Add_Click({ Load-Apps })
$BtnSelAll.Add_Click({  foreach ($o in @($script:AppsView)) { $o.Selected = $true  }; Refresh-Grid $GridApps })
$BtnSelNone.Add_Click({ foreach ($o in $script:AppsCol)     { $o.Selected = $false }; Refresh-Grid $GridApps })

# --------- right-click actions on the application list ---------
function Get-PickedApp {
    $a = $GridApps.SelectedItem
    if (-not $a) { Tell 'Click a row first (the row itself, not the tick box).'; return $null }
    $a
}
$MnuDetails.Add_Click({
    $a = Get-PickedApp; if (-not $a) { return }
    $d = @(
        "Name             : $($a.Name)"
        "Version          : $($a.Version)"
        "Publisher        : $($a.Publisher)"
        "Source           : $($a.Source)"
        "Scope / arch     : $($a.Scope) / $($a.Arch)"
        "Size             : $(if ($a.SizeMB) { "$($a.SizeMB) MB" } else { 'not calculated' })"
        "Installed on     : $(if ($a.Installed) { $a.Installed } else { 'unknown' })"
        "Windows system   : $($a.IsSystem)"
        "Flagged risky    : $($a.IsProtected)"
        "Risk note        : $($a.Risk)"
        ''
        "Install location : $(if ($a.InstallLocation) { $a.InstallLocation } else { '-' })"
        "Package name     : $(if ($a.PackageFullName) { $a.PackageFullName } else { '-' })"
        "Uninstall cmd    : $(if ($a.UninstallString) { $a.UninstallString } else { '-' })"
        "Silent cmd       : $(if ($a.QuietUninstall) { $a.QuietUninstall } else { 'none registered' })"
        "Registry key     : $(if ($a.RegKey) { ($a.RegKey -replace '^Microsoft\.PowerShell\.Core\\Registry::','') } else { '-' })"
    ) -join "`r`n"
    Tell $d "Details - $($a.Name)"
})
$MnuFolder.Add_Click({
    $a = Get-PickedApp; if (-not $a) { return }
    $loc = $a.InstallLocation
    if (-not $loc -and $a.UninstallString) { $loc = Split-Path (WAM-Split-Uninstall $a.UninstallString).Exe -Parent }
    if ($loc -and (Test-Path -LiteralPath $loc)) { Start-Process explorer.exe $loc }
    else { Tell "No install folder recorded for $($a.Name)." }
})
$MnuCopy.Add_Click({
    $a = Get-PickedApp; if (-not $a) { return }
    $c = if ($a.QuietUninstall) { $a.QuietUninstall } elseif ($a.UninstallString) { $a.UninstallString }
         elseif ($a.PackageFullName) { "Remove-AppxPackage -Package $($a.PackageFullName) -AllUsers" }
         else { '' }
    if (-not $c) { Tell 'Nothing to copy - this item has no uninstall command.'; return }
    Set-Clipboard -Value $c
    Say 'Uninstall command copied to the clipboard.'
})
$MnuReg.Add_Click({
    $a = Get-PickedApp; if (-not $a) { return }
    if (-not $a.RegKey) { Tell 'This item does not come from the registry.'; return }
    $native = $a.RegKey -replace '^Microsoft\.PowerShell\.Core\\Registry::',''
    try {
        $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Applets\Regedit'
        if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
        Set-ItemProperty -Path $k -Name 'LastKey' -Value ("Computer\" + $native)
    } catch { }
    Start-Process regedit.exe
})

$BtnSizes.Add_Click({
    $list = @($script:AppsCol | Where-Object { $_.SizeMB -le 0 -and $_.InstallLocation })
    if (-not $list) { Tell 'Every app already shows a size.'; return }
    # NOTE: the worker must NOT touch these objects - they are bound to a live DataGrid and
    # a property set from a worker thread raises PropertyChanged off the UI thread. It hands
    # back plain numbers and the UI thread writes them.
    $script:SizeTargets = $list
    Start-Work -Body '$o=@(); $n=0; $t=@($Items).Count; foreach ($i in $Items) { $n++; WAM-P $Prog $n $t "Measuring $($i.Name)"; $o += (WAM-FolderSize $i.InstallLocation 4) }; ,$o' `
        -JobArgs @{ Items = $list } -Status "Measuring $($list.Count) install folders..." -OnDone {
            param($r)
            $vals = @(Flatten $r)
            for ($k = 0; $k -lt $vals.Count -and $k -lt $script:SizeTargets.Count; $k++) {
                $script:SizeTargets[$k].SizeMB = [double]$vals[$k]
            }
            Refresh-Grid $GridApps
            Say "Sizes calculated for $($vals.Count) app(s)."
        }
})

$BtnExport.Add_Click({
    $f = Join-Path $script:AppRoot ("Installed-Apps_{0:yyyy-MM-dd_HHmm}.csv" -f (Get-Date))
    $script:AppsCol | Select-Object Name,Version,Publisher,Source,Scope,Arch,SizeMB,Installed,IsSystem,IsProtected,Risk,InstallLocation |
        Export-Csv -Path $f -NoTypeInformation -Encoding UTF8
    Say "Exported to $f"
    Tell "Saved:`r`n$f"
})

$BtnUninstall.Add_Click({
    $sel = @($script:AppsCol | Where-Object { $_.Selected })
    if (-not $sel) { Tell 'Tick the box next to the apps you want to remove first.'; return }

    $names = ($sel | Select-Object -First 30 | ForEach-Object { " - $($_.Name)" }) -join "`r`n"
    if ($sel.Count -gt 30) { $names += "`r`n ... and $($sel.Count - 30) more" }
    if (-not (Ask "Uninstall these $($sel.Count) application(s)?`r`n`r`n$names" 'Confirm uninstall')) { return }

    $risky = @($sel | Where-Object { $_.IsProtected -or $_.IsSystem })
    if ($risky) {
        $rn = ($risky | Select-Object -First 20 | ForEach-Object { " - $($_.Name)  ($($_.Risk))" }) -join "`r`n"
        $msg = "ARE YOU SURE?`r`n`r`n$($risky.Count) of the items you picked are Windows system components, " +
               "drivers or shared runtimes:`r`n`r`n$rn`r`n`r`n" +
               "Removing these can break Windows features, other installed programs, or stop the PC booting normally. " +
               "Nothing is blocked - this is your call.`r`n`r`nRemove them anyway?"
        if (-not (Ask $msg 'SECOND CONFIRMATION - risky removal' 'Warning')) { return }
        if (Ask "Create a system restore point first? Strongly recommended before removing system components." 'Restore point') {
            Set-Busy 'Creating restore point...' $true
            $out = WAM-New-RestorePoint
            Set-Busy 'Ready' $false
            Tell $out
        }
    }

    $deep = [bool]$ChkDeep.IsChecked
    $perm = [bool]$ChkPerm.IsChecked
    if ($deep -and $perm) {
        if (-not (Ask ("ARE YOU SURE?`r`n`r`nLeftover folders will be DELETED, not moved to the quarantine folder. " +
                       "There is no undo for that.`r`n`r`nUntick `"Delete for good`" if you would rather be able to put them back.") `
                      'SECOND CONFIRMATION - permanent delete' 'Warning')) { return }
    }
    $others = @($script:AppsCol | Where-Object { $_.Selected -ne $true })
    Start-Work -Body '$res=@(); $n=0; $t=@($Items).Count; foreach ($i in $Items) { $n++; WAM-P $Prog $n $t "Removing $($i.Name)"; $u = WAM-Uninstall-App -App $i -Quiet $true; $lf = ""; if ($Deep) { WAM-P $Prog $n $t "Clearing files left by $($i.Name)"; $lf = WAM-Deep-Remove -App $i -OtherApps $Others -QuarantineDir $Quar -Permanent $Perm }; $res += ([pscustomobject]@{ Name=$i.Name; Status=$u.Status; Detail=$u.Detail; Leftovers=$lf }) }; ,$res' `
        -JobArgs @{ Items = $sel; Deep = $deep; Perm = $perm; Quar = $script:QuarDir; Others = $others } `
        -Status "Removing $($sel.Count) application(s)..." -OnDone {
            param($r)
            $rows = @(Flatten $r)
            $ok = @($rows | Where-Object { $_.Status -eq 'Removed' }).Count
            $txt = ($rows | ForEach-Object {
                $line = "{0,-9} {1}  {2}" -f $_.Status, $_.Name, $_.Detail
                if ($_.Leftovers) { $line += "`r`n           files: $($_.Leftovers)" }
                $line }) -join "`r`n"
            Write-Log "Uninstall batch: $ok of $($rows.Count) removed. $txt"
            Tell ("Removed $ok of $($rows.Count).`r`n`r`n$txt`r`n`r`n" +
                  "Anything moved to quarantine is in AppManager-Data\Quarantine - delete that folder once you are happy nothing broke.")
            Load-Apps
        }
})

# ================================================================= UPDATES
function Load-Updates {
    Start-Work -Body 'WAM-Get-Upgrades' -Status 'Asking winget what is out of date...' -OnDone {
        param($r)
        $script:UpdCol.Clear()
        foreach ($u in (Flatten $r)) { $script:UpdCol.Add($u) }
        if ($script:UpdCol.Count -eq 0) {
            $TxtUpdLog.Text = "No winget upgrades found." + "`r`n" +
                "If you expected some: open Terminal and run 'winget upgrade' to check winget is installed and its sources are working."
            Say 'Everything winget knows about is up to date.'
        } else {
            $TxtUpdLog.Text = "$($script:UpdCol.Count) update(s) available. All ticked by default - untick anything you want to leave alone."
            Say "$($script:UpdCol.Count) updates available."
        }
    }
}

function Run-Updates($items) {
    if (-not $items) { Tell 'Nothing selected to update.'; return }
    $TxtUpdLog.Text = "Updating $($items.Count) package(s)...`r`n"
    Start-Work -Body '$o=@(); $n=0; $t=@($Items).Count; foreach ($i in $Items) { $n++; WAM-P $Prog $n $t "Updating $($i.Name)"; $o += (WAM-Invoke-Upgrade -Id $i.Id) }; ,$o' `
        -JobArgs @{ Items = $items } -Status "Updating $($items.Count) package(s)..." -OnDone {
            param($r)
            $rows = @(Flatten $r)
            $sb = New-Object Text.StringBuilder
            foreach ($x in $rows) {
                [void]$sb.AppendLine(("=== {0}  (exit {1})" -f $x.Id, $x.ExitCode))
                [void]$sb.AppendLine($x.Output)
                [void]$sb.AppendLine('')
            }
            $TxtUpdLog.Text = $sb.ToString()
            $ok = @($rows | Where-Object { $_.ExitCode -eq 0 }).Count
            Say "Updated $ok of $($rows.Count)."
            Load-Updates
        }
}

$BtnCheckUpd.Add_Click({
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        $TxtUpdLog.Text = "winget is not installed on this PC.`r`nInstall 'App Installer' from the Microsoft Store, then come back to this tab."
        Tell "winget was not found.`r`n`r`nInstall 'App Installer' from the Microsoft Store and this tab will work."
        return
    }
    Load-Updates
})
$BtnUpdSel.Add_Click({ Run-Updates @($script:UpdCol | Where-Object { $_.Selected }) })
$BtnUpdAll.Add_Click({ Run-Updates @($script:UpdCol) })
$BtnStoreUpd.Add_Click({
    Set-Busy 'Triggering Microsoft Store update scan...' $true
    $m = WAM-Scan-StoreUpdates
    Set-Busy 'Ready' $false
    $TxtUpdLog.Text = $m
    Tell $m
})
$BtnWinUpd.Add_Click({ Start-Process 'ms-settings:windowsupdate' })

# ==================================================== STARTUP AND SERVICES
function Update-SvcFilter {
    $script:SQ = $TxtSearchSvc.Text.Trim()
    $script:SMode = if ($CmbKind.SelectedItem) { [string]$CmbKind.SelectedItem.Content } else { 'Everything' }
    $script:SvcView.Filter = [Predicate[object]] {
        param($o)
        if (-not $script:Expert -and $o.Safety -eq 'Risky') { return $false }   # beginner mode
        $q = $script:SQ
        if ($q -and -not (($o.Name -and $o.Name -like "*$q*") -or ($o.Command -and $o.Command -like "*$q*"))) { return $false }
        switch ($script:SMode) {
            'Programs that start with Windows'    { return ($o.Kind -like 'Startup*') }
            'Background services'         { return ($o.Kind -eq 'Service') }
            'Scheduled jobs'  { return ($o.Kind -eq 'Scheduled task') }
            'Services running right now'      { return ($o.Kind -eq 'Service' -and $o.State -eq 'Running') }
            'Not made by Microsoft'      { return (-not $o.IsProtected -and $o.Command -match '(?i)Program Files|ProgramData|AppData') }
            default                 { return $true }
        }
    }
    $script:SvcView.Refresh()
}

function Load-Startup {
    Start-Work -Body 'WAM-Get-Startup' -Status 'Auditing startup entries, services and scheduled tasks...' -OnDone {
        param($r)
        $script:SvcCol.Clear()
        foreach ($s in (Flatten $r)) { $script:SvcCol.Add($s) }
        Update-SvcFilter
        Say "$($script:SvcCol.Count) startup items, services and tasks found."
    }
}
$BtnScanSvc.Add_Click({ Load-Startup })
$TxtSearchSvc.Add_TextChanged({ Update-SvcFilter })
$CmbKind.Add_SelectionChanged({ Update-SvcFilter })

function Toggle-Selected([string]$Mode) {
    $sel = @($script:SvcCol | Where-Object { $_.Selected })
    if (-not $sel) { Tell 'Tick the items you want to change first.'; return }
    $names = ($sel | Select-Object -First 25 | ForEach-Object { " - [$($_.Kind)] $($_.Name)" }) -join "`r`n"
    if (-not (Ask "$Mode these $($sel.Count) item(s)?`r`n`r`n$names" "Confirm $Mode")) { return }
    $crit = @($sel | Where-Object { $_.IsProtected })
    if ($crit -and $Mode -eq 'Disable') {
        $cn = ($crit | Select-Object -First 15 | ForEach-Object { " - $($_.Name)  ($($_.Advice))" }) -join "`r`n"
        if (-not (Ask ("ARE YOU SURE?`r`n`r`n$($crit.Count) of these are Windows-critical:`r`n`r`n$cn`r`n`r`n" +
                       "Disabling them can stop Windows booting or leave the PC unprotected. Nothing is blocked - your call.`r`n`r`nDisable anyway?") `
                      'SECOND CONFIRMATION - critical item' 'Warning')) { return }
    }
    Start-Work -Body '$o=@(); $n=0; $t=@($Items).Count; foreach ($i in $Items) { $n++; WAM-P $Prog $n $t "$Mode $($i.Name)"; $o += ("{0}: {1}" -f $i.Name, (WAM-Toggle-Startup -Item $i -Mode $Mode -BackupDir $Backup)) }; ,$o' `
        -JobArgs @{ Items = $sel; Mode = $Mode; Backup = $script:BackupDir } -Status "$Mode in progress..." -OnDone {
            param($r)
            $lines = (Flatten $r) -join "`r`n"
            Write-Log "Toggle result: $lines"
            Tell $lines 'Result'
            Load-Startup
        }
}
$BtnDisable.Add_Click({ Toggle-Selected 'Disable' })
$BtnEnable.Add_Click({ Toggle-Selected 'Enable' })

# ========================================================== SYSTEM HEALTH
function Run-HealthCheck {
    Start-Work -Body 'WAM-Get-Health' -Status 'Collecting OS, hardware, disk, security and event data...' -OnDone {
        param($r); $TxtHealth.Text = ((Flatten $r) -join "`r`n"); Say 'Health report ready.' }
}
$BtnHealth.Add_Click({ Run-HealthCheck })
$BtnSfc.Add_Click({
    if (Ask "Run 'sfc /scannow'? It repairs corrupted Windows system files and takes 10-30 minutes in its own window.") {
        Start-Process 'cmd.exe' -ArgumentList '/k sfc /scannow' -Verb RunAs } })
$BtnDism.Add_Click({
    if (Ask "Run DISM /RestoreHealth? It repairs the Windows component store using Windows Update. Needs an internet connection.") {
        Start-Process 'cmd.exe' -ArgumentList '/k DISM /Online /Cleanup-Image /RestoreHealth' -Verb RunAs } })
$BtnChkdsk.Add_Click({
    if (Ask "Schedule a full disk check of $env:SystemDrive for the next restart?") {
        Start-Process 'cmd.exe' -ArgumentList "/k chkdsk $env:SystemDrive /f /r" -Verb RunAs } })
$BtnSaveHealth.Add_Click({
    if (-not $TxtHealth.Text) { Tell 'Run the report first.'; return }
    $f = Join-Path $script:AppRoot ("System-Health_{0:yyyy-MM-dd_HHmm}.txt" -f (Get-Date))
    $TxtHealth.Text | Set-Content -Path $f -Encoding UTF8
    Tell "Saved:`r`n$f"
})

# ================================================================ CLEANUP
function Run-CleanScan {
    if ($script:AppsCol.Count -eq 0) { Tell 'Press "Show my apps" on the My apps tab first - the leftover scan needs to know what is installed before it can tell what is left over.'; return }
    Start-Work -Body 'WAM-Get-Cleanup -Apps $Apps' -JobArgs @{ Apps = @($script:AppsCol) } `
        -Status 'Scanning caches, temp folders and orphaned app data...' -OnDone {
            param($r)
            $script:CleanCol.Clear()
            foreach ($c in (Flatten $r)) { $script:CleanCol.Add($c) }
            $tot = [math]::Round((($script:CleanCol | Measure-Object SizeMB -Sum).Sum), 1)
            $TxtCleanSum.Text = "$($script:CleanCol.Count) items found, about $tot MB recoverable. " +
                "Junk/cache rows are pre-ticked. Leftover folders are moved to quarantine (reversible), never deleted outright."
            Say "Scan finished - about $tot MB of junk found."
        }
}
$BtnScanClean.Add_Click({ Run-CleanScan })
$BtnBigFiles.Add_Click({
    if (-not (Ask "Scan $env:SystemDrive for files over 100 MB? This walks the whole drive and can take a couple of minutes.")) { return }
    Start-Work -Body 'WAM-Get-BigFiles -Root $Root -Top 60' -JobArgs @{ Root = "$env:SystemDrive\" } `
        -Status 'Hunting for large files...' -OnDone {
            param($r)
            foreach ($c in (Flatten $r)) { $script:CleanCol.Add($c) }
            Say 'Large-file scan complete. They are listed for review only - nothing is pre-selected.'
        }
})
$BtnCleanRun.Add_Click({
    $sel = @($script:CleanCol | Where-Object { $_.Selected })
    if (-not $sel) { Tell 'Tick what you want cleaned first.'; return }
    $tot = [math]::Round((($sel | Measure-Object SizeMB -Sum).Sum), 1)
    $names = ($sel | Select-Object -First 25 | ForEach-Object { " - [$($_.Action)] $($_.Name)" }) -join "`r`n"
    if (-not (Ask "Clean $($sel.Count) item(s), about $tot MB?`r`n`r`n$names" 'Confirm cleanup')) { return }
    $hard = @($sel | Where-Object { $_.Action -notlike 'Quarantine*' })
    if ($hard) {
        if (-not (Ask ("ARE YOU SURE?`r`n`r`n$($hard.Count) of these are deleted permanently and cannot be undone " +
                       "(emptied folders, Recycle Bin, registry keys).`r`n`r`nContinue?") 'SECOND CONFIRMATION' 'Warning')) { return }
    }
    Start-Work -Body '$o=@(); $n=0; $t=@($Items).Count; foreach ($i in $Items) { $n++; WAM-P $Prog $n $t "Cleaning $($i.Name)"; $o += (WAM-Do-Cleanup -Item $i -QuarantineDir $Quar) }; ,$o' `
        -JobArgs @{ Items = $sel; Quar = $script:QuarDir } -Status 'Cleaning...' -OnDone {
            param($r)
            $lines = (Flatten $r) -join "`r`n"
            Write-Log "Cleanup: $lines"
            Tell $lines 'Cleanup finished'
            $script:CleanCol.Clear()
            $TxtCleanSum.Text = 'Cleanup done. Scan again to see what is left. Quarantined folders are in AppManager-Data\Quarantine - delete that folder once you are happy nothing broke.'
        }
})
$BtnOpenQuar.Add_Click({ Start-Process explorer.exe $script:QuarDir })

# ================================================================= HEADER
$BtnRestore.Add_Click({
    if (-not (Ask 'Create a system restore point now? Do this before removing system apps or disabling services.')) { return }
    Set-Busy 'Creating restore point...' $true
    $m = WAM-New-RestorePoint
    Set-Busy 'Ready' $false
    Tell $m
})
$BtnOpenData.Add_Click({ Start-Process explorer.exe (Split-Path $script:LogDir -Parent) })

# ============================================================== HARDWARE TAB
$BtnHw.Add_Click({
    Start-Work -Body 'WAM-Get-Hardware' -Status 'Interrogating the hardware: board, CPU, memory modules, SMART, battery...' -OnDone {
        param($r); $TxtHw.Text = ((Flatten $r) -join "`r`n"); Say 'Hardware scan complete.' }
})
$BtnHwSave.Add_Click({
    if (-not $TxtHw.Text) { Tell 'Run the hardware scan first.'; return }
    $f = Join-Path $script:AppRoot ("Hardware-Report_{0:yyyy-MM-dd_HHmm}.txt" -f (Get-Date))
    $TxtHw.Text | Set-Content -Path $f -Encoding UTF8
    Tell "Saved:`r`n$f"
})
$BtnDevMgr.Add_Click({ Start-Process devmgmt.msc })

$script:LiveTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:LiveTimer.Interval = [TimeSpan]::FromSeconds(2)

function Update-Meters {
    try {
        $c = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction SilentlyContinue).PercentProcessorTime
        if ($null -ne $c) { $MtrCpu.Value = [math]::Min(100, [int]$c); $LblCpu.Text = "$([int]$c)% busy" }

        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($os -and $os.TotalVisibleMemorySize) {
            $usedMB = $os.TotalVisibleMemorySize - $os.FreePhysicalMemory
            $pct = [math]::Round($usedMB / $os.TotalVisibleMemorySize * 100)
            $MtrRam.Value = $pct
            $LblRam.Text = "{0}%  {1:N1} of {2:N1} GB" -f $pct, ($usedMB/1MB), ($os.TotalVisibleMemorySize/1MB)
        }

        $d = (Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'" -ErrorAction SilentlyContinue).PercentDiskTime
        if ($null -ne $d) { $MtrDisk.Value = [math]::Min(100, [int]$d); $LblDisk.Text = "$([math]::Min(100,[int]$d))% of the time" }

        $top = Get-Process -ErrorAction SilentlyContinue | Sort-Object WorkingSet64 -Descending | Select-Object -First 5
        $LblProcs.Text = (($top | ForEach-Object { "{0,-24} {1,7:N0} MB" -f $_.ProcessName, ($_.WorkingSet64/1MB) }) -join "`r`n")
    } catch { }
}

$script:LiveTimer.Add_Tick({ Update-Meters })
$ChkLive.Add_Click({
    if ($ChkLive.IsChecked) { Update-Meters; $script:LiveTimer.Start(); Say 'Live monitor running (updates every 2 seconds).' }
    else { $script:LiveTimer.Stop(); Say 'Live monitor stopped.' }
})

# ====================================================== SELECT ALL / NONE
function Set-All($col, [bool]$val, $grid) {
    foreach ($o in $col) { $o.Selected = $val }
    Refresh-Grid $grid
    Say $(if ($val) { "Selected $(@($col).Count) item(s)." } else { 'Selection cleared.' })
}
$BtnUpdAllSel.Add_Click({ Set-All $script:UpdCol   $true  $GridUpd })
$BtnUpdNone.Add_Click({   Set-All $script:UpdCol   $false $GridUpd })
$BtnSvcAll.Add_Click({    foreach ($o in @($script:SvcView)) { $o.Selected = $true }; Refresh-Grid $GridSvc
                          Say "Selected $(@($script:SvcView).Count) shown item(s)." })
$BtnSvcNone.Add_Click({   Set-All $script:SvcCol   $false $GridSvc })
$BtnCleanAll.Add_Click({  Set-All $script:CleanCol $true  $GridClean })
$BtnCleanNone.Add_Click({ Set-All $script:CleanCol $false $GridClean })
$BtnCleanSafe.Add_Click({
    $n = 0
    foreach ($o in $script:CleanCol) {
        $safe = ($o.Action -like 'Quarantine*') -or
                ($o.Category -in 'Junk / cache','Windows cache','Browser cache','App cache','Logs','Crash data','Empty folder','Dead shortcut')
        $o.Selected = $safe
        if ($safe) { $n++ }
    }
    Refresh-Grid $GridClean
    Say "Selected $n reversible or safe item(s) - permanent deletions left unticked."
})

# ========================================================== CACHE AND RAM TAB
$script:CacheCol = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$GridCache.ItemsSource = $script:CacheCol
$script:CacheView = [Windows.Data.CollectionViewSource]::GetDefaultView($script:CacheCol)
$script:CacheView.Filter = [Predicate[object]] { param($o) if (-not $script:Expert -and $o.Safety -eq 'Risky') { return $false }; $true }

function Show-Mem {
    $m = WAM-Mem-State
    if (-not $m.TotalMB) { $LblMemUse.Text = 'unavailable'; return $m }
    $usePct = [math]::Round($m.InUseMB * 100 / $m.TotalMB)
    $cchPct = [math]::Round($m.CachedMB * 100 / $m.TotalMB)
    $MtrMemUse.Value = $usePct
    $MtrMemCache.Value = $cchPct
    $LblMemUse.Text   = "{0:N0} MB of {1:N0} MB  ({2}%)   free {3:N0} MB" -f $m.InUseMB, $m.TotalMB, $usePct, $m.AvailMB
    $LblMemCache.Text = "standby {0:N0} MB   modified {1:N0} MB   kernel file cache {2:N0} MB" -f $m.StandbyMB, $m.ModifiedMB, $m.CacheMB
    $m
}

$BtnMemRefresh.Add_Click({ [void](Show-Mem); Say 'Memory reading refreshed.' })

function Run-FreeMemory {
    $before = Show-Mem
    Start-Work -Body 'WAM-Mem-Clean -Steps $Steps' `
        -JobArgs @{ Steps = @('workingsets','modified','standby','filecache') } `
        -Status 'Freeing cached RAM: trimming working sets, flushing modified pages, purging the standby list...' -OnDone {
            param($r)
            $x = @(Flatten $r)[0]
            $freed = $x.After.AvailMB - $x.Before.AvailMB
            $TxtCacheLog.Text = @(
                "MEMORY BEFORE   in use {0:N0} MB | standby {1:N0} MB | modified {2:N0} MB | free {3:N0} MB" -f $x.Before.InUseMB, $x.Before.StandbyMB, $x.Before.ModifiedMB, $x.Before.AvailMB
                "MEMORY AFTER    in use {0:N0} MB | standby {1:N0} MB | modified {2:N0} MB | free {3:N0} MB" -f $x.After.InUseMB,  $x.After.StandbyMB,  $x.After.ModifiedMB,  $x.After.AvailMB
                ''
                ($x.Log -join "`r`n")
                ''
                ("RECLAIMED: {0:N0} MB" -f $freed)
            ) -join "`r`n"
            [void](Show-Mem)
            Say ("Freed {0:N0} MB of memory that Windows was holding as cache." -f $freed)
        }
}
$BtnMemNow.Add_Click({ Run-FreeMemory })

$BtnCacheScan.Add_Click({
    Start-Work -Body 'WAM-Get-CacheTasks' -Status 'Measuring memory, GPU shader caches and system caches...' -OnDone {
        param($r)
        $script:CacheCol.Clear()
        foreach ($t in (Flatten $r)) { $script:CacheCol.Add($t) }
        $tot = [math]::Round((($script:CacheCol | Measure-Object SizeMB -Sum).Sum), 0)
        [void](Show-Mem)
        $TxtCacheLog.Text = "$($script:CacheCol.Count) cache targets found, about $tot MB measurable. Safe ones are pre-ticked."
        Say "Cache scan complete - about $tot MB across $($script:CacheCol.Count) targets."
    }
})

$BtnCacheAll.Add_Click({  Set-All $script:CacheCol $true  $GridCache })
$BtnCacheNone.Add_Click({ Set-All $script:CacheCol $false $GridCache })
$BtnCacheSafe.Add_Click({
    $risky = @('gpu-driver','sys-eventlog','sys-compstore','sys-store','sys-clip')
    $n = 0
    foreach ($o in $script:CacheCol) {
        $o.Selected = ($risky -notcontains $o.Key)
        if ($o.Selected) { $n++ }
    }
    Refresh-Grid $GridCache
    Say "Selected $n safe target(s) - driver restart, event logs and component store left out."
})

$BtnCacheRun.Add_Click({
    $sel = @($script:CacheCol | Where-Object { $_.Selected })
    if (-not $sel) { Tell 'Tick what you want cleared first, or press Scan all caches.'; return }
    $names = ($sel | Select-Object -First 25 | ForEach-Object { " - $($_.Name)" }) -join "`r`n"
    if (-not (Ask "Clear these $($sel.Count) cache(s)?`r`n`r`n$names" 'Confirm cache clean')) { return }

    $loud = @($sel | Where-Object { $_.Key -in 'gpu-driver','sys-eventlog','sys-compstore','sys-icon' })
    if ($loud) {
        $ln = ($loud | ForEach-Object { " - $($_.Name)`r`n     $($_.Impact)" }) -join "`r`n"
        if (-not (Ask ("ARE YOU SURE?`r`n`r`nSome of these interrupt what you are doing or cannot be undone:`r`n`r`n$ln`r`n`r`nGo ahead?") `
                      'SECOND CONFIRMATION' 'Warning')) { return }
    }

    $before = WAM-Mem-State
    $script:MemBefore = $before
    Start-Work -Body '$o=@(); $n=0; $t=@($Items).Count; foreach ($i in $Items) { $n++; WAM-P $Prog $n $t "Clearing: $($i.Name)"; $res = WAM-Run-CacheTask -Task $i; $o += ([pscustomobject]@{ Key=$i.Key; Name=$i.Name; Result=$res }) }; ,$o' `
        -JobArgs @{ Items = $sel } -Status "Clearing $($sel.Count) cache(s)..." -OnDone {
            param($r)
            $rows = @(Flatten $r)
            foreach ($row in $rows) {
                $target = $script:CacheCol | Where-Object { $_.Key -eq $row.Key } | Select-Object -First 1
                if ($target) { $target.Result = $row.Result }      # UI thread writes it
            }
            $lines = ($rows | ForEach-Object { "{0}  ->  {1}" -f $_.Name, $_.Result }) -join "`r`n"
            $after = WAM-Mem-State
            $b = $script:MemBefore
            $TxtCacheLog.Text = $lines + "`r`n`r`n" +
                ("MEMORY  before: {0:N0} MB free / {1:N0} MB standby     after: {2:N0} MB free / {3:N0} MB standby     net {4:+#,##0;-#,##0;0} MB" -f
                    $b.AvailMB, $b.StandbyMB, $after.AvailMB, $after.StandbyMB, ($after.AvailMB - $b.AvailMB))
            Refresh-Grid $GridCache
            [void](Show-Mem)
            Write-Log "Cache clean: $lines"
            Say 'Cache clean finished - see the log pane for what each one did.'
        }
})

# ====================================================== PRIVACY AND TWEAKS
$script:TweakCol = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$GridTweak.ItemsSource = $script:TweakCol
$script:TweakView = [Windows.Data.CollectionViewSource]::GetDefaultView($script:TweakCol)

function Update-TweakFilter {
    $script:TQ = $TxtTweakSearch.Text.Trim()
    $script:TCat = if ($CmbTweakCat.SelectedItem) { [string]$CmbTweakCat.SelectedItem.Content } else { 'Everything' }
    $script:TweakView.Filter = [Predicate[object]] {
        param($o)
        if (-not $script:Expert -and ($o.Safety -eq 'Risky' -or $o.MakesManaged)) { return $false }   # beginner mode
        $q = $script:TQ
        if ($q -and -not (($o.Name -and $o.Name -like "*$q*") -or ($o.Effect -and $o.Effect -like "*$q*") -or ($o.Detail -and $o.Detail -like "*$q*"))) { return $false }
        switch ($script:TCat) {
            'Everything'      { return $true }
            'Not yet applied' { return ($o.State -ne 'Applied') }
            default           { return ($o.Category -eq $script:TCat) }
        }
    }
    $script:TweakView.Refresh()
    $applied = @($script:TweakCol | Where-Object { $_.State -eq 'Applied' }).Count
    $pol = @($script:TweakCol | Where-Object { $_.MakesManaged }).Count
    $TxtTweakCount.Text = "$(@($script:TweakView).Count) shown / $($script:TweakCol.Count) total  -  $applied already applied, $pol write a policy key"
}

function Load-Tweaks {
    Start-Work -Body 'WAM-Get-Tweaks' -Status 'Reading the current value of every privacy setting...' -OnDone {
        param($r)
        $script:TweakCol.Clear()
        foreach ($t in (Flatten $r)) { $script:TweakCol.Add($t) }
        Update-TweakFilter
        Say "Read $($script:TweakCol.Count) privacy settings."
    }
}
$BtnTweakScan.Add_Click({ Load-Tweaks })
$TxtTweakSearch.Add_TextChanged({ Update-TweakFilter })
$CmbTweakCat.Add_SelectionChanged({ Update-TweakFilter })
$BtnTweakAll.Add_Click({ foreach ($o in @($script:TweakView)) { $o.Selected = $true }; Refresh-Grid $GridTweak
                         Say "Selected $(@($script:TweakView).Count) shown tweak(s)." })
$BtnTweakNone.Add_Click({ Set-All $script:TweakCol $false $GridTweak })
$BtnTweakNoPol.Add_Click({
    $n = 0
    foreach ($o in $script:TweakCol) { $o.Selected = (-not $o.MakesManaged); if ($o.Selected) { $n++ } }
    Refresh-Grid $GridTweak
    Say "Selected $n tweak(s) that do NOT write a policy key - none of these will make Windows call your PC managed."
})

function Run-Tweaks([bool]$Revert) {
    $sel = @($script:TweakCol | Where-Object { $_.Selected })
    if (-not $sel) { Tell 'Tick the tweaks you want first. Press "Read current settings" if the list is empty.'; return }
    $verb = if ($Revert) { 'Revert' } else { 'Apply' }
    $lines = ($sel | Select-Object -First 20 | ForEach-Object { " - $($_.Name)" }) -join "`r`n"
    if (-not (Ask "$verb these $($sel.Count) setting(s)?`r`n`r`n$lines`r`n`r`nEvery affected key is exported to AppManager-Data\Backups first." "Confirm $verb")) { return }

    if (-not $Revert) {
        $pol = @($sel | Where-Object { $_.MakesManaged })
        if ($pol) {
            $pn = ($pol | ForEach-Object { " - $($_.Name)" }) -join "`r`n"
            if (-not (Ask ("ARE YOU SURE?`r`n`r`n$($pol.Count) of these write a Group Policy key:`r`n`r`n$pn`r`n`r`n" +
                           "After applying them, Settings and Edge will say `"Some settings are managed by your organisation`". " +
                           "That is Windows reacting to the policy key, not a real organisation - and Revert removes it again.`r`n`r`n" +
                           "Apply them anyway?") 'SECOND CONFIRMATION - these create the managed banner' 'Warning')) { return }
        }
        $heavy = @($sel | Where-Object { $_.Key -in 'loc-off','net-remote','app-background','net-llmnr' })
        if ($heavy) {
            $hn = ($heavy | ForEach-Object { " - $($_.Name)`r`n     $($_.Effect)" }) -join "`r`n"
            if (-not (Ask "ARE YOU SURE?`r`n`r`nThese change how the PC behaves day to day:`r`n`r`n$hn`r`n`r`nGo ahead?" 'SECOND CONFIRMATION' 'Warning')) { return }
        }
    }

    Start-Work -Body '$o=@(); $n=0; $t=@($Items).Count; foreach ($i in $Items) { $n++; WAM-P $Prog $n $t "$Verb : $($i.Name)"; $res = WAM-Apply-Tweak -Item $i -BackupDir $Backup -Revert $Rev; $o += ([pscustomobject]@{ Key=$i.Key; Name=$i.Name; Result=$res }) }; ,$o' `
        -JobArgs @{ Items = $sel; Backup = $script:BackupDir; Rev = $Revert; Verb = $verb } `
        -Status "$verb in progress..." -OnDone {
            param($r)
            $rows = @(Flatten $r)
            foreach ($row in $rows) {
                $target = $script:TweakCol | Where-Object { $_.Key -eq $row.Key } | Select-Object -First 1
                if ($target) { $target.Result = $row.Result }      # UI thread writes it
            }
            $txt = ($rows | ForEach-Object { "{0}  ->  {1}" -f $_.Name, $_.Result }) -join "`r`n"
            Write-Log "Tweaks: $txt"
            Refresh-Grid $GridTweak
            Tell ($txt + "`r`n`r`nSign out and back in for everything to take effect.`r`n`r`nBackups: $($script:BackupDir)") 'Finished'
            Load-Tweaks
        }
}
$BtnTweakApply.Add_Click({ Run-Tweaks $false })
$BtnTweakRevert.Add_Click({ Run-Tweaks $true })

# ========================================================== PC OWNERSHIP TAB
$BtnOrgDiag.Add_Click({
    Start-Work -Body 'WAM-Managed-Report -M (WAM-Get-Managed)' -Status 'Checking domain, Entra ID, MDM enrolment and policy keys...' -OnDone {
        param($r)
        $TxtOrg.Text = ((Flatten $r) -join "`r`n")
        Say 'Diagnosis complete - read the verdict at the top.'
    }
})
$BtnOrgClear.Add_Click({
    if (-not (Ask ("Clear leftover policy configuration?`r`n`r`n" +
                   "This only proceeds if the PC is NOT genuinely domain-joined, Entra ID joined or MDM enrolled - " +
                   "if it is, nothing is touched and you get an explanation instead.`r`n`r`n" +
                   "Every policy key is exported to a .reg file first, with a RESTORE-EVERYTHING.bat next to it.") 'Confirm')) { return }
    if (-not (Ask ("ARE YOU SURE?`r`n`r`nThis removes ALL local policy settings, which may include things you set on purpose:`r`n" +
                   " - Windows Defender exclusions or policy settings`r`n" +
                   " - Windows Update deferral settings`r`n" +
                   " - any policy-based privacy tweak applied from this tool`r`n" +
                   " - browser policies, if that box is ticked`r`n`r`n" +
                   "All of it is backed up and one click restores it. Continue?") 'SECOND CONFIRMATION' 'Warning')) { return }
    Start-Work -Body 'WAM-Clear-OrgPolicies -BackupDir $Backup -IncludeBrowsers $Br' `
        -JobArgs @{ Backup = $script:BackupDir; Br = [bool]$ChkOrgBrowsers.IsChecked } `
        -Status 'Backing up and clearing policy configuration...' -OnDone {
            param($r)
            $txt = (Flatten $r) -join "`r`n"
            $TxtOrg.Text = $txt
            Write-Log "Org policy clear: $txt"
            if ($txt -like 'REFUSED*') { Tell $txt 'Not a leftover - really managed' 'Warning' }
            else { Tell ($txt + "`r`n`r`nSign out and back in to see the banner disappear.") 'Done' }
        }
})
$BtnOrgBackup.Add_Click({ Start-Process explorer.exe $script:BackupDir })
$BtnOrgWork.Add_Click({ Start-Process 'ms-settings:workplace' })

# ============================================== BEGINNER / ADVANCED MODE
$script:Expert = $false

function Apply-Mode {
    $script:Expert = [bool]$ChkExpert.IsChecked
    $vis = if ($script:Expert) { 'Visible' } else { 'Collapsed' }
    # things a beginner should not meet by accident
    foreach ($c in @($BtnBigFiles, $BtnCleanAll, $BtnCacheAll, $BtnTweakAll,
                     $BtnOrgClear, $ChkOrgBrowsers, $BtnDism, $BtnChkdsk, $ChkFeatures, $ChkPerm)) {
        if ($c) { $c.Visibility = $vis }
    }
    foreach ($v in @($script:AppsView, $script:SvcView, $script:TweakView, $script:CacheView, $script:CleanView, $script:CliView)) {
        if ($v) { try { $v.Refresh() } catch { } }
    }
    if ($script:Expert) {
        Say 'Advanced mode: everything is shown, including the options that can break things.'
    } else {
        Say 'Beginner mode: risky options are hidden. Tick "Show advanced options" to see them.'
    }
}
$ChkExpert.Add_Click({ Apply-Mode })

# ================================= PLAIN-ENGLISH EXPLANATION BAR
function Explain($row) {
    if (-not $row) { return }
    $bits = @()
    foreach ($p in 'Name','Safety') { if ($row.PSObject.Properties[$p] -and $row.$p) { $bits += "$($row.$p)" } }
    $head = if ($bits.Count -ge 2) { "$($bits[0])   [$($bits[1])]" } elseif ($bits.Count) { $bits[0] } else { '' }
    $body = ''
    foreach ($p in 'Plain','Effect','Reason','Impact','Risk','Advice','Detail') {
        if ($row.PSObject.Properties[$p] -and $row.$p) { $body = [string]$row.$p; break }
    }
    $extra = ''
    if ($row.PSObject.Properties['Action'] -and $row.Action) { $extra = "   ->  $($row.Action)" }
    elseif ($row.PSObject.Properties['State'] -and $row.State) { $extra = "   ->  currently: $($row.State)" }
    $TxtExplain.Text = (@($head, $body) | Where-Object { $_ }) -join '  -  '
    if ($extra) { $TxtExplain.Text = $TxtExplain.Text + $extra }
}
foreach ($g in @($GridApps, $GridUpd, $GridSvc, $GridClean, $GridCache, $GridTweak, $GridCli)) {
    $g.Add_SelectionChanged({ Explain $args[0].SelectedItem })
}

# ========================================================= START HERE PAGE
function Select-Tab([string]$Contains) {
    foreach ($t in $Tabs.Items) {
        if ("$($t.Header)" -like "*$Contains*") { $Tabs.SelectedItem = $t; return }
    }
}

$BtnQuickApps.Add_Click({ Select-Tab 'My apps'; Load-Apps })
$BtnQuickCli.Add_Click({ Select-Tab 'Command-line'; Load-Cli })
$BtnQuickPrivacy.Add_Click({ Select-Tab 'Privacy'; Load-Tweaks })
$BtnQuickCheck.Add_Click({
    Select-Tab 'Health check'
    Run-HealthCheck
})
$BtnQuickUpdate.Add_Click({
    Select-Tab 'Updates'
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        Tell "Your PC does not have winget, the tool Windows uses to update programs.`r`n`r`nInstall 'App Installer' from the Microsoft Store, then come back and try again."
        return
    }
    Load-Updates
})
$BtnQuickRam.Add_Click({
    Select-Tab 'Speed up'
    Run-FreeMemory
})
$BtnQuickClean.Add_Click({
    Select-Tab 'Free up space'
    if ($script:AppsCol.Count -eq 0) {
        # the leftover scan compares folders against installed apps, so read them first
        $script:AfterApps = { Run-CleanScan }
        Say 'Reading your installed programs first - the junk scan needs that list.'
        Load-Apps
        return
    }
    Run-CleanScan
})

# =================================================== COMMAND-LINE TOOLS TAB
$script:CliCol = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$GridCli.ItemsSource = $script:CliCol
$script:CliView = [Windows.Data.CollectionViewSource]::GetDefaultView($script:CliCol)

function Update-CliFilter {
    $script:CQ = $TxtCliSearch.Text.Trim()
    $script:CMgr = if ($CmbCliMgr.SelectedItem) { [string]$CmbCliMgr.SelectedItem.Content } else { 'Everything' }
    $script:CliView.Filter = [Predicate[object]] {
        param($o)
        if (-not $script:Expert -and $o.Safety -eq 'Risky') { return $false }
        $q = $script:CQ
        if ($q -and -not (($o.Name -and $o.Name -like "*$q*") -or ($o.InstallLocation -and $o.InstallLocation -like "*$q*"))) { return $false }
        if ($script:CMgr -ne 'Everything' -and $o.Source -ne $script:CMgr) { return $false }
        $true
    }
    $script:CliView.Refresh()
    $mb = [math]::Round((@($script:CliView | Measure-Object SizeMB -Sum).Sum), 0)
    $TxtCliCount.Text = "$(@($script:CliView).Count) shown of $($script:CliCol.Count) found  -  about $mb MB"
}

function Load-Cli {
    Start-Work -Body 'WAM-Get-CliApps' -Status 'Looking through winget, Chocolatey, Scoop, npm, pip, pipx, .NET, PowerShell, Cargo, Go and WSL...' -OnDone {
        param($r)
        $script:CliCol.Clear()
        foreach ($c in (Flatten $r)) { $script:CliCol.Add($c) }
        Update-CliFilter
        if ($script:CliCol.Count -eq 0) {
            $TxtExplain.Text = 'Nothing found. That simply means you have not installed anything from a terminal - no package managers are present on this PC.'
        }
        Say "Found $($script:CliCol.Count) command-line tool(s)."
    }
}
$BtnCliScan.Add_Click({ Load-Cli })
$TxtCliSearch.Add_TextChanged({ Update-CliFilter })
$CmbCliMgr.Add_SelectionChanged({ Update-CliFilter })
$BtnCliAll.Add_Click({ foreach ($o in @($script:CliView)) { $o.Selected = $true }; Refresh-Grid $GridCli
                       Say "Ticked $(@($script:CliView).Count) tool(s)." })
$BtnCliNone.Add_Click({ Set-All $script:CliCol $false $GridCli })
$BtnCliCopy.Add_Click({
    $a = $GridCli.SelectedItem
    if (-not $a) { Tell 'Click a row first.'; return }
    if (-not $a.UninstallString) { Tell 'That one has no removal command.'; return }
    Set-Clipboard -Value $a.UninstallString
    Say "Copied:  $($a.UninstallString)"
})
$BtnCliRemove.Add_Click({
    $sel = @($script:CliCol | Where-Object { $_.Selected })
    if (-not $sel) { Tell 'Tick the tools you want removed first. Press "Find command-line tools" if the list is empty.'; return }
    $lines = ($sel | Select-Object -First 25 | ForEach-Object { " - $($_.Name)`r`n     runs:  $($_.UninstallString)" }) -join "`r`n"
    if (-not (Ask "Remove these $($sel.Count) command-line tool(s)?`r`n`r`n$lines" 'Confirm removal')) { return }
    $risky = @($sel | Where-Object { $_.Safety -eq 'Risky' })
    if ($risky) {
        $rn = ($risky | ForEach-Object { " - $($_.Name)`r`n     $($_.Risk)" }) -join "`r`n"
        if (-not (Ask "ARE YOU SURE?`r`n`r`n$rn`r`n`r`nGo ahead?" 'SECOND CONFIRMATION' 'Warning')) { return }
    }
    $deep = [bool]$ChkCliDeep.IsChecked
    $others = @($script:CliCol | Where-Object { $_.Selected -ne $true })
    Start-Work -Body '$res=@(); $n=0; $t=@($Items).Count; foreach ($i in $Items) { $n++; WAM-P $Prog $n $t "Removing $($i.Name)"; $u = WAM-Uninstall-App -App $i -Quiet $true; $lf = ""; if ($Deep) { $lf = WAM-Deep-Remove -App $i -OtherApps $Others -QuarantineDir $Quar -Permanent $false }; $res += ([pscustomobject]@{ Name=$i.Name; Status=$u.Status; Detail=$u.Detail; Leftovers=$lf }) }; ,$res' `
        -JobArgs @{ Items = $sel; Deep = $deep; Quar = $script:QuarDir; Others = $others } `
        -Status "Removing $($sel.Count) command-line tool(s)..." -OnDone {
            param($r)
            $rows = @(Flatten $r)
            $ok = @($rows | Where-Object { $_.Status -eq 'Removed' }).Count
            $txt = ($rows | ForEach-Object {
                $line = "{0,-9} {1}  {2}" -f $_.Status, $_.Name, $_.Detail
                if ($_.Leftovers) { $line += "`r`n           files: $($_.Leftovers)" }
                $line }) -join "`r`n"
            Write-Log "CLI removal: $txt"
            Tell "Removed $ok of $($rows.Count).`r`n`r`n$txt"
            Load-Cli
        }
})

$win.Add_Closed({
    try { $script:Poll.Stop() } catch { }
    try { $script:LiveTimer.Stop() } catch { }
    try { $script:Pool.Close(); $script:Pool.Dispose() } catch { }
    Write-Log 'Session ended.'
})

# first load
$win.Add_ContentRendered({ Apply-Mode; Load-Apps })
Say 'Starting up...'
[void]$win.ShowDialog()
