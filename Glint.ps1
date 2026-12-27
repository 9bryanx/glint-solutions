<#
    Glint Solutions - a Windows 10/11 tune-up tool.
    This script is the whole app. The .exe is a small launcher with this file inside.

    Where to change things
      1. Settings and data    names, colours, tweaks, app list, removable apps, clean-up targets
      2. Engine               functions that touch the system (run on a background thread)
      3. Interface            XAML
      4. Behaviour            wires the interface to the engine

    To add a tweak, copy an entry in $Tweaks. Undo needs no code: the original
    values are saved before anything changes and put back when it is switched off.
#>

# region Preflight ----------------------------------------------------------
$AppName = 'Glint Solutions'
$Self    = $PSCommandPath
$Admin   = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $Admin -or $PSVersionTable.PSEdition -eq 'Core' -or -not [Environment]::Is64BitProcess) {
    if (-not $Self) {
        Write-Host "$AppName needs Windows PowerShell (not PowerShell 7) opened with 'Run as administrator'."
        return
    }
    $sys = 'System32'
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) { $sys = 'Sysnative' }
    $exe = "$env:SystemRoot\$sys\WindowsPowerShell\v1.0\powershell.exe"
    try {
        Start-Process -FilePath $exe -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -STA -ExecutionPolicy Bypass -File `"$Self`"" -ErrorAction Stop
    } catch {
        Write-Host "$AppName needs administrator rights to change Windows settings. Run it again and choose Yes."
    }
    return
}
# endregion Preflight

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# region 1. Settings and data -----------------------------------------------
$DataDir      = Join-Path $env:LOCALAPPDATA 'GlintSolutions'
$BackupFile   = Join-Path $DataDir 'original-settings.json'
$LogFile      = Join-Path $DataDir 'activity.log'
[void][IO.Directory]::CreateDirectory($DataDir)

$Adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$Cdm = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'

# Reg rows: path, value name, value when on, Windows default ($null = value absent), type
# After:    what must happen before the change shows ('Explorer', 'Sign out', 'Restart' or '')
# Live:     Windows is told straight away, so no sign-out is needed
# Rec:      included in "Select recommended"
# NVIDIA:   see $NvidiaSettings. Written to the driver's global profile. IDs are from NVIDIA's NvApiDriverSettings.h; the two low latency ones from NVIDIA Profile Inspector.
# Min:      lowest Windows build the tweak applies to (22000 = Windows 11)
# Missing:  what Windows does when the value is absent, if that is the same as "on"
function Entry($Path, $Name, $Value, $Default, $Type = 'DWord', $Missing = $null) {
    @{ Path = $Path; Name = $Name; Value = $Value; Default = $Default; Type = $Type; Missing = $Missing }
}
$Tweaks = @(
    @{ Id = 'GameDvr'; Group = 'Speed'; Name = 'Stop background game recording'; Rec = $true; After = 'Restart'
       Desc = 'Game Bar stops capturing clips while you play, which frees some GPU time.'
       Reg = @((Entry 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0 1), (Entry 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0 1)) }
    @{ Id = 'GameMode'; Group = 'Speed'; Name = 'Game Mode'; Rec = $true; After = ''; Live = $true
       Desc = 'Windows favors the game in front and holds back updates while you play. Windows turns this on by itself.'
       Reg = @((Entry 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1 0 'DWord' 1), (Entry 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 1 0 'DWord' 1)) }
    @{ Id = 'PowerPlan'; Group = 'Speed'; Name = 'High performance power plan'; After = ''; Special = 'PowerPlan'
       Desc = 'The processor stays at higher clocks. Uses more power, so leave it off on a laptop battery.' }
    @{ Id = 'UltimatePlan'; Group = 'Speed'; Name = 'Ultimate performance power plan'; After = ''; Special = 'UltimatePlan'; Caution = $true
       Desc = 'The hidden workstation plan: the PC never eases off. Desktops only, with more heat and power for a small gain over High performance.' }
    @{ Id = 'Hags'; Group = 'Graphics'; Name = 'Hardware GPU scheduling'; After = 'Restart'; Caution = $true
       Desc = 'The graphics card manages its own queue. Helps some games and hurts others, so compare before and after.'
       Reg = @(,(Entry 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2 1)) }
    @{ Id = 'MouseAccel'; Group = 'Speed'; Name = 'Turn off mouse acceleration'; After = ''; Live = $true
       Desc = 'The pointer moves the same distance however fast you move your hand.'
       Reg = @((Entry 'HKCU:\Control Panel\Mouse' 'MouseSpeed' '0' '1' 'String'), (Entry 'HKCU:\Control Panel\Mouse' 'MouseThreshold1' '0' '6' 'String'), (Entry 'HKCU:\Control Panel\Mouse' 'MouseThreshold2' '0' '10' 'String')) }
    @{ Id = 'MenuDelay'; Group = 'Speed'; Name = 'Open menus faster'; Rec = $true; After = ''; Live = $true
       Desc = 'Cuts the pause before submenus open from 400 ms to 100 ms.'
       Reg = @(,(Entry 'HKCU:\Control Panel\Desktop' 'MenuShowDelay' '100' '400' 'String')) }
    @{ Id = 'Animations'; Group = 'Speed'; Name = 'Turn off window animations'; After = 'Explorer'; Live = $true
       Desc = 'Windows and taskbar buttons appear at once. Most noticeable on older PCs.'
       Reg = @((Entry 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' '0' '1' 'String'), (Entry $Adv 'TaskbarAnimations' 0 1)) }
    @{ Id = 'Transparency'; Group = 'Speed'; Name = 'Turn off transparency'; After = ''; Live = $true
       Desc = 'Solid taskbar and menus, which is a little less work for integrated graphics.'
       Reg = @(,(Entry 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 0 1)) }
    @{ Id = 'EdgeBackground'; Group = 'Speed'; Name = 'Stop Edge running in the background'; Rec = $true; After = 'Restart'
       Desc = 'Edge no longer preloads at sign-in or stays open after you close it. Edge will say it is managed.'
       Reg = @((Entry 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'StartupBoostEnabled' 0 $null), (Entry 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'BackgroundModeEnabled' 0 $null)) }

    @{ Id = 'BackgroundApps'; Group = 'Speed'; Name = 'Stop Store apps running in the background'; After = 'Restart'; Caution = $true
       Desc = 'Frees memory and processor time. Alerts from Store apps such as WhatsApp or Phone Link may only arrive while they are open.'
       Reg = @(,(Entry 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy' 'LetAppsRunInBackground' 2 $null)) }
    @{ Id = 'FolderTypes'; Group = 'Speed'; Name = 'Open big folders faster'; After = 'Sign out'
       Desc = 'File Explorer stops guessing what kind of files are inside. Folders you have opened before keep their view.'
       Reg = @(,(Entry 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell' 'FolderType' 'NotSpecified' $null 'String')) }
    @{ Id = 'Indexing'; Group = 'Speed'; Name = 'Turn off search indexing'; After = ''; Caution = $true; Services = @('WSearch')
       Desc = 'Less background disk work, mostly worth it on a hard drive. Searching for files gets much slower.' }
    @{ Id = 'SvcHost'; Group = 'Speed'; Name = 'Combine Windows services'; After = 'Restart'; Caution = $true
       Desc = 'Saves some memory on PCs with 12 GB or less. No use with more, and it can upset Xbox services.'
       Reg = @(,(Entry 'HKLM:\SYSTEM\CurrentControlSet\Control' 'SvcHostSplitThresholdInKB' 67108864 3670016)) }
    @{ Id = 'Mpo'; Group = 'Graphics'; Name = 'Turn off multiplane overlay'; After = 'Restart'; Caution = $true
       Desc = 'A fix for flicker, stutter or black flashes, not a speed boost. Skip it if you have none of those.'
       Reg = @(,(Entry 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' 'OverlayTestMode' 5 $null)) }

    @{ Id = 'MaxRefresh'; Group = 'Graphics'; Name = 'Highest refresh rate'; After = ''; Special = 'MaxRefresh'
       Desc = 'Runs each monitor at its own top speed. If one flickers or goes black, you can put just that one back. With no answer, all of them go back.' }
    # Shown on the NVIDIA page, not in the tweak list. Its contents are in $NvidiaSettings.
    @{ Id = 'NvidiaMax'; Group = 'NVIDIA'; Page = 'Nvidia'; Name = 'NVIDIA settings'; After = 'Games'; Desc = '' }

    @{ Id = 'Telemetry'; Group = 'Privacy'; Name = 'Send only required diagnostic data'; Rec = $true; After = 'Restart'
       Desc = 'Limits data sent to Microsoft and stops the telemetry service. Leave off on a work-managed PC.'
       Reg = @(,(Entry 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 1 $null)); Services = @('DiagTrack') }
    @{ Id = 'AdId'; Group = 'Privacy'; Name = 'Turn off the advertising ID'; Rec = $true; After = ''
       Desc = 'Apps can no longer use a shared ID to follow you between them.'
       Reg = @(,(Entry 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 0 1)) }
    @{ Id = 'Tailored'; Group = 'Privacy'; Name = 'Turn off tailored experiences'; Rec = $true; After = ''
       Desc = 'Windows stops using your diagnostic data to pick tips and offers.'
       Reg = @(,(Entry 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled' 0 1)) }
    @{ Id = 'Suggestions'; Group = 'Privacy'; Name = 'Block suggested apps and tips'; Rec = $true; After = 'Sign out'
       Desc = 'No silent installs of promoted apps, and fewer suggestions in Start and Settings.'
       Reg = @((Entry $Cdm 'SilentInstalledAppsEnabled' 0 1), (Entry $Cdm 'SystemPaneSuggestionsEnabled' 0 1), (Entry $Cdm 'SoftLandingEnabled' 0 1), (Entry $Cdm 'SubscribedContent-338388Enabled' 0 1), (Entry $Cdm 'SubscribedContent-338389Enabled' 0 1)) }
    @{ Id = 'WebSearch'; Group = 'Privacy'; Name = 'Remove web results from Start search'; Rec = $true; After = 'Explorer'
       Desc = 'Start searches this PC only and no longer sends what you type to Bing.'
       Reg = @(,(Entry 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' 1 $null)) }
    @{ Id = 'Activity'; Group = 'Privacy'; Name = 'Turn off activity history'; After = 'Sign out'
       Desc = 'Windows stops recording which apps and files you open.'
       Reg = @((Entry 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'PublishUserActivities' 0 $null), (Entry 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'UploadUserActivities' 0 $null)) }
    @{ Id = 'Recall'; Group = 'Privacy'; Name = 'Turn off Recall snapshots'; After = 'Restart'; Min = 26100
       Desc = 'On Copilot+ PCs, stops saving pictures of your screen and deletes the ones already saved. Undo cannot bring those back.'; Caution = $true
       Reg = @(,(Entry 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1 $null)) }
    @{ Id = 'Delivery'; Group = 'Privacy'; Name = 'Stop sharing updates with other PCs'; After = ''
       Desc = 'Your connection is no longer used to send Windows updates to other people.'
       Reg = @(,(Entry 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0 $null)) }

    @{ Id = 'Extensions'; Group = 'Desktop'; Name = 'Show file extensions'; Rec = $true; After = 'Explorer'
       Desc = 'See .pdf, .exe and the rest, which makes disguised files easier to spot.'
       Reg = @(,(Entry $Adv 'HideFileExt' 0 1)) }
    @{ Id = 'Hidden'; Group = 'Desktop'; Name = 'Show hidden files'; After = 'Explorer'
       Desc = 'File Explorer lists hidden files and folders.'
       Reg = @(,(Entry $Adv 'Hidden' 1 2)) }
    @{ Id = 'ThisPc'; Group = 'Desktop'; Name = 'Open File Explorer to This PC'; After = 'Explorer'
       Desc = 'Start at your drives instead of Home.'
       Reg = @(,(Entry $Adv 'LaunchTo' 1 $null)) }
    @{ Id = 'ClassicMenu'; Group = 'Desktop'; Name = 'Full right-click menu'; After = 'Explorer'; Min = 22000
       Desc = 'Skips the short Windows 11 menu and shows every option straight away.'
       Reg = @(,(Entry 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32' '' '' $null 'String')) }
    @{ Id = 'TaskbarLeft'; Group = 'Desktop'; Name = 'Align the taskbar left'; After = ''; Live = $true; Min = 22000
       Desc = 'Moves Start back to the corner.'
       Reg = @(,(Entry $Adv 'TaskbarAl' 0 1)) }
    @{ Id = 'Widgets'; Group = 'Desktop'; Name = 'Remove Widgets'; After = 'Restart'; Min = 22000
       Desc = 'Takes the weather and news panel off the taskbar and stops its processes.'
       Reg = @(,(Entry 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' 0 $null)) }
    @{ Id = 'EndTask'; Group = 'Desktop'; Name = 'Add End task to the taskbar'; After = ''; Live = $true; Min = 22631
       Desc = 'Right-click a frozen app on the taskbar to close it.'
       Reg = @(,(Entry "$Adv\TaskbarDeveloperSettings" 'TaskbarEndTask' 1 $null)) }
    @{ Id = 'DarkMode'; Group = 'Desktop'; Name = 'Dark mode'; After = ''; Live = $true
       Desc = 'Dark apps, taskbar and Start.'
       Reg = @((Entry 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme' 0 1), (Entry 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'SystemUsesLightTheme' 0 1)) }
    @{ Id = 'StickyKeys'; Group = 'Desktop'; Name = 'Stop the Sticky Keys pop-up'; After = ''; Live = $true
       Desc = 'Pressing Shift five times no longer interrupts you.'
       Reg = @(,(Entry 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags' '506' '510' 'String')) }

    @{ Id = 'FastStartup'; Group = 'Disk'; Name = 'Shut down fully'; After = ''
       Desc = 'Turns off Fast Startup. Fixes some driver and dual-boot problems, but starting up takes longer.'
       Reg = @(,(Entry 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' 0 1)) }
    @{ Id = 'Hibernate'; Group = 'Disk'; Name = 'Turn off hibernation'; After = ''; Special = 'Hibernate'; Caution = $true
       Desc = 'Frees several GB. A laptop that runs flat while asleep will lose unsaved work.' }
)

# The NVIDIA page. Ids are the driver settings behind each row; every option lists one value per id ($null = leave alone).
# Best is what "Maximize FPS" picks. Fine lists options that are just as fast, so it leaves those alone.
$OffOn = [ordered]@{ 'Off' = @(0); 'On' = @(1) }
$NvidiaSettings = @(
    @{ Name = 'Low latency mode'; Best = 'Ultra'; Ids = @(0x0005F543, 0x10835000, 0x007BA09E); Options = [ordered]@{ 'Off' = @(0, 0, 0); 'On' = @(1, 0, 1); 'Ultra' = @(2, 1, 1) } }
    @{ Name = 'Power management'; Best = 'Maximum performance'; Ids = @(0x1057EB71); Options = [ordered]@{ 'Normal' = @(5); 'Adaptive' = @(0); 'Maximum performance' = @(1) } }
    @{ Name = 'Vertical sync'; Best = 'Off'; Ids = @(0x00A879CF); Options = [ordered]@{ 'Set in game' = @(0x60925292); 'Off' = @(0x08416747); 'On' = @(0x47814940); 'Fast' = @(0x18888888) } }
    @{ Name = 'Preferred refresh rate'; Best = 'Highest available'; Ids = @(0x0064B541); Options = [ordered]@{ 'Set in game' = @(0); 'Highest available' = @(1) } }
    @{ Name = 'Max frame rate'; Best = 'No limit'; Ids = @(0x10835002); Options = [ordered]@{ 'No limit' = @(0); '30 FPS' = @(30); '60 FPS' = @(60); '90 FPS' = @(90); '120 FPS' = @(120); '141 FPS' = @(141); '144 FPS' = @(144); '162 FPS' = @(162); '165 FPS' = @(165); '237 FPS' = @(237); '240 FPS' = @(240); '300 FPS' = @(300); '360 FPS' = @(360) } }
    @{ Name = 'Triple buffering'; Best = 'Off'; Ids = @(0x20FDD1F9); Options = $OffOn }
    @{ Name = 'Shader cache size'; Best = '16 GB'; Fine = @('100 GB', 'Unlimited'); Ids = @(0x00AC8497); Options = [ordered]@{ '1 GB' = @(0x400); '5 GB' = @(0x1400); '10 GB' = @(0x2800); '16 GB' = @(0x4000); '100 GB' = @(0x19000); 'Unlimited' = @(4294967295) } }
    @{ Name = 'Texture filtering quality'; Best = 'High performance'; Ids = @(0x00CE2691); Options = [ordered]@{ 'High quality' = @(4294967286); 'Quality' = @(0); 'Performance' = @(10); 'High performance' = @(20) } }
    @{ Name = 'Anisotropic optimizations'; Best = 'On'; Ids = @(0x00E73211, 0x0084CD70); Options = [ordered]@{ 'Off' = @(0, 0); 'On' = @(1, 1) } }
    @{ Name = 'Trilinear optimization'; Best = 'On'; Ids = @(0x002ECAF2); Options = [ordered]@{ 'Off' = @(1); 'On' = @(0) } }
    @{ Name = 'Negative LOD bias'; Best = 'Allow'; Ids = @(0x0019BB68); Options = [ordered]@{ 'Allow' = @(0); 'Clamp' = @(1) } }
    @{ Name = 'Anisotropic filtering'; Best = 'Set in game'; Fine = @('Off'); Ids = @(0x10D2BB16, 0x101E61A9); Options = [ordered]@{ 'Set in game' = @(0, $null); 'Off' = @(1, 1); '2x' = @(1, 2); '4x' = @(1, 4); '8x' = @(1, 8); '16x' = @(1, 16) } }
    @{ Name = 'Antialiasing mode'; Best = 'Set in game'; Ids = @(0x107EFC5B); Options = [ordered]@{ 'Set in game' = @(0) } }
    @{ Name = 'FXAA'; Best = 'Off'; Ids = @(0x1074C972); Options = $OffOn }
    @{ Name = 'MFAA'; Best = 'Off'; Ids = @(0x0098C1AC); Options = $OffOn }
    @{ Name = 'Transparency antialiasing'; Best = 'Off'; Ids = @(0x10FC2D9C, 0x10D48A85); Options = [ordered]@{ 'Off' = @(0, 0); 'Multisample' = @(4, 0) } }
    @{ Name = 'Ambient occlusion'; Best = 'Off'; Ids = @(0x00667329); Options = [ordered]@{ 'Off' = @(0); 'Performance' = @(1); 'Quality' = @(2); 'High quality' = @(3) } }
)
$NvidiaIds = [uint32[]]@($NvidiaSettings | ForEach-Object { $_.Ids })
# what the driver does when a setting has never been touched, where that is not 0
$NvidiaDefaults = @{ [uint32]0x1057EB71 = 5; [uint32]0x00A879CF = 0x60925292; [uint32]0x00AC8497 = 0x4000; [uint32]0x101E61A9 = 1 }

# winget package IDs: https://github.com/microsoft/winget-pkgs
$Apps = [ordered]@{
    'Browsers'      = [ordered]@{ 'Brave' = 'Brave.Brave'; 'Chrome' = 'Google.Chrome'; 'Firefox' = 'Mozilla.Firefox' }
    'Gaming'        = [ordered]@{ 'Discord' = 'Discord.Discord'; 'Epic Games' = 'EpicGames.EpicGamesLauncher'; 'GOG Galaxy' = 'GOG.Galaxy'; 'MSI Afterburner' = 'Guru3D.Afterburner'; 'Steam' = 'Valve.Steam' }
    'Everyday'      = [ordered]@{ '7-Zip' = '7zip.7zip'; 'Bitwarden' = 'Bitwarden.Bitwarden'; 'Everything search' = 'voidtools.Everything'; 'KeePassXC' = 'KeePassXCTeam.KeePassXC'; 'LibreOffice' = 'TheDocumentFoundation.LibreOffice'; 'Notepad++' = 'Notepad++.Notepad++'; 'Obsidian' = 'Obsidian.Obsidian'; 'PowerToys' = 'Microsoft.PowerToys'; 'qBittorrent' = 'qBittorrent.qBittorrent'; 'ShareX' = 'ShareX.ShareX'; 'SumatraPDF' = 'SumatraPDF.SumatraPDF'; 'WinDirStat' = 'WinDirStat.WinDirStat' }
    'Chat and calls' = [ordered]@{ 'Signal' = 'OpenWhisperSystems.Signal'; 'Slack' = 'SlackTechnologies.Slack'; 'Telegram' = 'Telegram.TelegramDesktop'; 'Zoom' = 'Zoom.Zoom' }
    'Media'         = [ordered]@{ 'Audacity' = 'Audacity.Audacity'; 'Blender' = 'BlenderFoundation.Blender'; 'GIMP' = 'GIMP.GIMP.3'; 'HandBrake' = 'HandBrake.HandBrake'; 'Inkscape' = 'Inkscape.Inkscape'; 'OBS Studio' = 'OBSProject.OBSStudio'; 'VLC' = 'VideoLAN.VLC' }
    'Hardware'      = [ordered]@{ 'CPU-Z' = 'CPUID.CPU-Z'; 'CrystalDiskInfo' = 'CrystalDewWorld.CrystalDiskInfo'; 'CrystalDiskMark' = 'CrystalDewWorld.CrystalDiskMark'; 'Fan Control' = 'Rem0o.FanControl'; 'GPU-Z' = 'TechPowerUp.GPU-Z'; 'HWiNFO' = 'REALiX.HWiNFO' }
    'Development'   = [ordered]@{ 'Docker Desktop' = 'Docker.DockerDesktop'; 'Git' = 'Git.Git'; 'GitHub Desktop' = 'GitHub.GitHubDesktop'; 'Neovim' = 'Neovim.Neovim'; 'Node.js LTS' = 'OpenJS.NodeJS.LTS'; 'PowerShell 7' = 'Microsoft.PowerShell'; 'Python 3.14' = 'Python.Python.3.14'; 'VS Code' = 'Microsoft.VisualStudioCode'; 'Windows Terminal' = 'Microsoft.WindowsTerminal' }
}

# Only apps the Microsoft Store can put back. Store, Photos, Calculator and Security are left out on purpose.
$Removable = [ordered]@{
    'Microsoft.549981C3F5F10' = 'Cortana'; 'Microsoft.BingNews' = 'News'; 'Microsoft.BingWeather' = 'Weather'
    'Clipchamp.Clipchamp' = 'Clipchamp'; 'Microsoft.Copilot' = 'Copilot'; 'Microsoft.WindowsFeedbackHub' = 'Feedback Hub'
    'Microsoft.GetHelp' = 'Get Help'; 'Microsoft.Getstarted' = 'Tips'; 'Microsoft.WindowsMaps' = 'Maps'
    'Microsoft.MicrosoftOfficeHub' = 'Microsoft 365 hub'; 'Microsoft.MicrosoftSolitaireCollection' = 'Solitaire Collection'
    'Microsoft.MixedReality.Portal' = 'Mixed Reality Portal'; 'Microsoft.Microsoft3DViewer' = '3D Viewer'
    'Microsoft.OutlookForWindows' = 'Outlook (new)'; 'Microsoft.People' = 'People'; 'Microsoft.YourPhone' = 'Phone Link'
    'Microsoft.PowerAutomateDesktop' = 'Power Automate'; 'MicrosoftCorporationII.QuickAssist' = 'Quick Assist'
    'Microsoft.SkypeApp' = 'Skype'; 'MSTeams' = 'Teams'; 'MicrosoftTeams' = 'Teams (personal)'; 'Microsoft.Todos' = 'To Do'
    'Microsoft.ZuneMusic' = 'Media Player'; 'Microsoft.ZuneVideo' = 'Films and TV'
    '7EE7776C.LinkedInforWindows' = 'LinkedIn'; 'king.com.CandyCrushSaga' = 'Candy Crush Saga'
    'SpotifyAB.SpotifyMusic' = 'Spotify'; 'BytedancePte.Ltd.TikTok' = 'TikTok'
}

# The temp folder can be set to anything on a PC. Only accept one that really is a temp folder.
function Get-TempFolder {
    $path = [IO.Path]::GetTempPath().TrimEnd('\')
    $parts = $path.Split('\')
    if ($parts.Count -ge 3 -and $path -match '^[A-Za-z]:\\' -and ($parts[-1] -match '^te?mp$' -or $parts[-2] -match '^te?mp$')) { $path }
}
# Hours: only touch files older than this, so running apps keep what they are using.
$CleanTargets = @(
    @{ Id = 'Temp';    Name = 'Temporary files';       On = $true;  Hours = 24; Desc = 'Leftovers from apps and installers, more than a day old.'; Paths = @(@(Get-TempFolder) + "$env:SystemRoot\Temp") }
    @{ Id = 'Updates'; Name = 'Downloaded updates';    On = $true;  Hours = 0;  Desc = 'Update installers Windows has kept. It downloads again anything it still needs.'; Paths = @("$env:SystemRoot\SoftwareDistribution\Download") }
    @{ Id = 'Dumps';   Name = 'Crash reports';         On = $true;  Hours = 0;  Desc = 'Memory dumps and error reports. Keep these if you are chasing a crash.'; Paths = @("$env:LOCALAPPDATA\CrashDumps", "$env:SystemRoot\Minidump", "$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:ProgramData\Microsoft\Windows\WER\ReportQueue") }
    @{ Id = 'Shaders'; Name = 'DirectX shader cache';  On = $false; Hours = 0;  Desc = 'Can fix graphics glitches. Games may stutter the next time they run while it rebuilds.'; Paths = @("$env:LOCALAPPDATA\D3DSCache") }
    @{ Id = 'Recycle'; Name = 'Recycle Bin';           On = $false; Hours = 0;  Desc = 'Permanently deletes everything in it, on every drive.'; Paths = @() }
    @{ Id = 'WinSxS';  Name = 'Old Windows components'; On = $false; Hours = 0; Desc = 'Replaced system files. Takes several minutes, and the size is only known afterwards.'; Paths = @() }
)
# endregion

# region 2. Engine ----------------------------------------------------------
if (-not ('GlintNative' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
public class WalkResult { public long Bytes; public int Files; public int Skipped; }
public static class GlintNative {
    [StructLayout(LayoutKind.Sequential)] struct MemStatus {
        public uint Length; public uint Load; public ulong Total; public ulong Avail;
        public ulong a; public ulong b; public ulong c; public ulong d; public ulong e; }
    [StructLayout(LayoutKind.Sequential)] struct BinInfo { public int cbSize; public long Size; public long Items; }
    [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx(ref MemStatus s);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHQueryRecycleBin(string root, ref BinInfo info);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int value, int size);
    static long lastIdle, lastTotal;

    public static double Cpu() {
        long i, k, u;
        if (!GetSystemTimes(out i, out k, out u)) return 0;
        long total = k + u, dt = total - lastTotal, di = i - lastIdle;
        bool first = lastTotal == 0;
        lastTotal = total; lastIdle = i;
        if (first || dt <= 0) return 0;
        return Math.Max(0, Math.Min(100, 100.0 * (dt - di) / dt));
    }
    public static double Mem() {
        MemStatus s = new MemStatus(); s.Length = (uint)Marshal.SizeOf(typeof(MemStatus));
        return GlobalMemoryStatusEx(ref s) ? s.Load : 0;
    }
    public static long BinSize() {
        BinInfo b = new BinInfo(); b.cbSize = Marshal.SizeOf(typeof(BinInfo));
        return SHQueryRecycleBin(null, ref b) == 0 ? b.Size : 0;
    }
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    // The console is started hidden, and Windows can apply that to the first window too.
    public static void Reveal(IntPtr h) { ShowWindow(h, 5); SetForegroundWindow(h); }
    public static void Frame(IntPtr h) {
        try { int d = 1; DwmSetWindowAttribute(h, 20, ref d, 4); int r = 2; DwmSetWindowAttribute(h, 33, ref r, 4); } catch { }
    }
    [DllImport("user32.dll", EntryPoint = "SystemParametersInfoW")] static extern bool Spi(uint action, uint a, int[] data, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeoutW(IntPtr h, uint msg, IntPtr w, string l, uint flags, uint ms, out IntPtr result);
    // Tells Windows about values already written to the registry, so they work without signing out.
    public static void GoLive(int[] mouse, int menuDelay, int animate, int stickyFlags) {
        Spi(0x0004, 0, mouse, 0); Spi(0x006B, (uint)menuDelay, null, 0);
        Spi(0x0049, 8, new int[] { 8, animate }, 0); Spi(0x003B, 8, new int[] { 8, stickyFlags }, 0);
        IntPtr x;
        foreach (string area in new string[] { "ImmersiveColorSet", "TraySettings", "WindowMetrics" })
            SendMessageTimeoutW(new IntPtr(0xFFFF), 0x001A, IntPtr.Zero, area, 0x0002, 300, out x);
    }
    // Adds up, and optionally deletes, files under a folder. Never follows links or
    // junctions, so nothing outside the folder can be reached. The folder itself stays.
    public static WalkResult Walk(string root, int minAgeHours, bool delete) {
        WalkResult r = new WalkResult();
        // last line of defence: never a relative path, a drive, a top-level folder, Windows itself or a user's own folders
        if (string.IsNullOrEmpty(root) || root.Length < 4 || root[1] != ':' || root[2] != '\\') return r;
        string full = Path.GetFullPath(root).TrimEnd('\\');
        if (full.Split('\\').Length < 3) return r;
        foreach (Environment.SpecialFolder f in new Environment.SpecialFolder[] { Environment.SpecialFolder.Windows, Environment.SpecialFolder.System, Environment.SpecialFolder.UserProfile,
            Environment.SpecialFolder.LocalApplicationData, Environment.SpecialFolder.ApplicationData, Environment.SpecialFolder.CommonApplicationData, Environment.SpecialFolder.ProgramFiles,
            Environment.SpecialFolder.ProgramFilesX86, Environment.SpecialFolder.MyDocuments, Environment.SpecialFolder.DesktopDirectory, Environment.SpecialFolder.MyPictures }) {
            string keep = Environment.GetFolderPath(f);
            if (keep.Length > 0 && (keep + "\\").StartsWith(full + "\\", StringComparison.OrdinalIgnoreCase)) return r;
        }
        DirectoryInfo d = new DirectoryInfo(full);
        if (d.Exists && (d.Attributes & FileAttributes.ReparsePoint) == 0)
            Visit(d, DateTime.UtcNow.AddHours(-minAgeHours), delete, r);
        return r;
    }
    static void Visit(DirectoryInfo dir, DateTime cutoff, bool delete, WalkResult r) {
        FileSystemInfo[] items;
        try { items = dir.GetFileSystemInfos(); } catch { r.Skipped++; return; }
        foreach (FileSystemInfo item in items) {
            try {
                if ((item.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                bool old = item.LastWriteTimeUtc <= cutoff && item.CreationTimeUtc <= cutoff;
                DirectoryInfo sub = item as DirectoryInfo;
                if (sub != null) {
                    Visit(sub, cutoff, delete, r);
                    if (delete && old && sub.GetFileSystemInfos().Length == 0) sub.Delete();
                } else if (old) {
                    long size = ((FileInfo)item).Length;
                    if (delete) { if ((item.Attributes & FileAttributes.ReadOnly) != 0) item.Attributes = FileAttributes.Normal; item.Delete(); }
                    r.Bytes += size; r.Files++;
                }
            } catch { r.Skipped++; }
        }
    }
}
public class NvValue { public uint Id; public bool Found; public bool User; public bool Default; public uint Value; }
public class DisplayRate { public string Device; public int Now; public int Max; public bool Main; public int Width; public int Height; public int[] Rates; }
// Talks to NVIDIA's own driver library (NVAPI) and to Windows' display settings.
public static class GlintGraphics {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadLibraryExW(string path, IntPtr file, uint flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] static extern IntPtr GetProcAddress(IntPtr module, string name);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate IntPtr QueryFn(uint id);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int VoidFn();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int CreateFn(out IntPtr session);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int SessionFn(IntPtr session);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int ProfileFn(IntPtr session, out IntPtr profile);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int GetFn(IntPtr session, IntPtr profile, uint id, IntPtr setting, ref uint reserved);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int SetFn(IntPtr session, IntPtr profile, IntPtr setting, uint a, uint b);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int ResetFn(IntPtr session, IntPtr profile, uint id);
    static QueryFn query; static bool tried;
    // NVDRS_SETTING, version 1: 12320 bytes, all fields 4-byte aligned
    const int Size = 12320, OffId = 4100, OffType = 4104, OffPlace = 4108, OffPredefined = 4112, OffHasDefault = 4116, OffCurrent = 8220;
    const int NotFound = -160;

    static T Fn<T>(uint id) where T : class {
        IntPtr p = query(id);
        if (p == IntPtr.Zero) throw new InvalidOperationException("This NVIDIA driver is too old for that setting.");
        return (T)(object)Marshal.GetDelegateForFunctionPointer(p, typeof(T));
    }
    public static bool HasNvidia() {
        if (tried) return query != null;
        tried = true;
        try {
            // full path, so a file dropped next to the program can never be loaded instead
            IntPtr dll = LoadLibraryExW(Path.Combine(Environment.SystemDirectory, "nvapi64.dll"), IntPtr.Zero, 0x800);
            if (dll == IntPtr.Zero) return false;
            IntPtr q = GetProcAddress(dll, "nvapi_QueryInterface");
            if (q == IntPtr.Zero) return false;
            query = (QueryFn)Marshal.GetDelegateForFunctionPointer(q, typeof(QueryFn));
            if (Fn<VoidFn>(0x0150e828)() != 0) query = null;
        } catch { query = null; }
        return query != null;
    }
    static void Check(int status, string what) {
        if (status != 0) throw new InvalidOperationException("The NVIDIA driver refused to " + what + " (code " + status + ").");
    }
    static IntPtr Blank(uint id) {
        IntPtr b = Marshal.AllocHGlobal(Size);
        for (int i = 0; i < Size; i += 4) Marshal.WriteInt32(b, i, 0);
        Marshal.WriteInt32(b, 0, Size | (1 << 16));
        Marshal.WriteInt32(b, OffId, unchecked((int)id));
        return b;
    }
    static void Open(out IntPtr s, out IntPtr p) {
        if (!HasNvidia()) throw new InvalidOperationException("No NVIDIA driver found.");
        Check(Fn<CreateFn>(0x0694d52e)(out s), "open its settings");
        try {
            Check(Fn<SessionFn>(0x375dbd6b)(s), "load its settings");
            Check(Fn<ProfileFn>(0x617bff9f)(s, out p), "find the global profile");
        } catch { Close(s); throw; }
    }
    static void Close(IntPtr s) { Fn<SessionFn>(0xdad9cff8)(s); }
    static NvValue ReadOne(IntPtr s, IntPtr p, uint id) {
        NvValue v = new NvValue(); v.Id = id;
        IntPtr b = Blank(id);
        try {
            uint x = 0;
            int status = Fn<GetFn>(0x73bf8338)(s, p, id, b, ref x);
            if (status == NotFound) return v;
            Check(status, "read a setting");
            v.Found = true;
            v.Value = unchecked((uint)Marshal.ReadInt32(b, OffCurrent));
            v.User = Marshal.ReadInt32(b, OffPlace) == 0 && Marshal.ReadInt32(b, OffPredefined) == 0;
            v.Default = Marshal.ReadInt32(b, OffHasDefault) != 0;
        } finally { Marshal.FreeHGlobal(b); }
        return v;
    }
    public static NvValue[] NvRead(uint[] ids) {
        IntPtr s, p; Open(out s, out p);
        try { NvValue[] r = new NvValue[ids.Length]; for (int i = 0; i < ids.Length; i++) r[i] = ReadOne(s, p, ids[i]); return r; }
        finally { Close(s); }
    }
    // reset[i] = true puts a setting back to the driver's default instead of writing values[i].
    // Nothing reaches the driver until the final save, so a failure part-way changes nothing.
    // Returns the ids this driver does not support; those are skipped, the rest still apply.
    public static uint[] NvWrite(uint[] ids, uint[] values, bool[] reset) {
        List<uint> refused = new List<uint>();
        IntPtr s, p; Open(out s, out p);
        try {
            for (int i = 0; i < ids.Length; i++) {
                if (reset[i]) {
                    NvValue v = ReadOne(s, p, ids[i]);
                    if (v.User) Check(Fn<ResetFn>(v.Default ? 0x53f0381eu : 0xe4a26362u)(s, p, ids[i]), "reset a setting");
                    continue;
                }
                IntPtr b = Blank(ids[i]);
                try {
                    Marshal.WriteInt32(b, OffCurrent, unchecked((int)values[i]));
                    if (Fn<SetFn>(0x577dd202)(s, p, b, 0, 0) != 0) refused.Add(ids[i]);
                } finally { Marshal.FreeHGlobal(b); }
            }
            if (refused.Count == ids.Length) throw new InvalidOperationException("The NVIDIA driver does not accept these settings.");
            Check(Fn<SessionFn>(0xfcbc7e14)(s), "save its settings");
        } finally { Close(s); }
        return refused.ToArray();
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct DisplayDevice {
        public int cb; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Text; public int Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct DevMode {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name; public short Spec, Driver, Size, Extra; public int Fields;
        public int X, Y, Orientation, FixedOutput; public short Color, Duplex, YRes, TT, Collate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Form; public short LogPixels; public int Bits, Width, Height, Flags, Hz;
        public int a, b, c, d, e, f, g, h; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevicesW(string dev, int i, ref DisplayDevice d, int flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettingsExW(string dev, int mode, ref DevMode m, int flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsExW(string dev, ref DevMode m, IntPtr h, int flags, IntPtr p);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "ChangeDisplaySettingsExW")] static extern int ReloadDisplay(string dev, IntPtr m, IntPtr h, int flags, IntPtr p);
    static DevMode NewMode() { DevMode m = new DevMode(); m.Size = (short)Marshal.SizeOf(typeof(DevMode)); return m; }

    public static DisplayRate[] Displays() {
        List<DisplayRate> list = new List<DisplayRate>();
        for (int i = 0; ; i++) {
            DisplayDevice d = new DisplayDevice(); d.cb = Marshal.SizeOf(typeof(DisplayDevice));
            if (!EnumDisplayDevicesW(null, i, ref d, 0)) break;
            if ((d.Flags & 1) == 0) continue;                       // not part of the desktop
            DevMode now = NewMode();
            if (!EnumDisplaySettingsExW(d.Name, -1, ref now, 0) || now.Hz < 2) continue;
            DisplayRate r = new DisplayRate(); r.Device = d.Name; r.Now = now.Hz; r.Max = now.Hz; r.Main = (d.Flags & 4) != 0; r.Width = now.Width; r.Height = now.Height;
            List<int> rates = new List<int>(); rates.Add(now.Hz);
            DevMode m = NewMode();
            // only modes Windows lists as safe for this monitor, same size and colour depth, not interlaced
            for (int k = 0; EnumDisplaySettingsExW(d.Name, k, ref m, 0); k++) {
                if (m.Width == now.Width && m.Height == now.Height && m.Bits == now.Bits && (m.Flags & 2) == 0 && m.Hz > 1) { if (m.Hz > r.Max) r.Max = m.Hz; if (!rates.Contains(m.Hz)) rates.Add(m.Hz); }
                m = NewMode();
            }
            rates.Sort(); rates.Reverse(); r.Rates = rates.ToArray();
            list.Add(r);
        }
        return list.ToArray();
    }
    public static void SetRate(string device, int hz, bool save) {
        DevMode m = NewMode();
        if (!EnumDisplaySettingsExW(device, -1, ref m, 0)) throw new InvalidOperationException("That monitor is no longer connected.");
        if (m.Hz == hz && !save) return;
        m.Hz = hz; m.Fields = 0x40000 | 0x80000 | 0x100000 | 0x400000;
        if (ChangeDisplaySettingsExW(device, ref m, IntPtr.Zero, 2, IntPtr.Zero) != 0) throw new InvalidOperationException("The monitor does not accept " + hz + " Hz.");
        if (ChangeDisplaySettingsExW(device, ref m, IntPtr.Zero, save ? 1 : 0, IntPtr.Zero) != 0) throw new InvalidOperationException("Windows could not switch to " + hz + " Hz.");
    }
    // Drops any refresh rate that was tried but not saved.
    public static void ReloadSaved() { ReloadDisplay(null, IntPtr.Zero, IntPtr.Zero, 0, IntPtr.Zero); }
}
'@
}

$Sync = [hashtable]::Synchronized(@{
    Log = [Collections.Concurrent.ConcurrentQueue[string]]::new()
    Busy = $false; Cancel = $false; Status = ''; Step = 0; Steps = 0
})

function Write-Log([string]$Text) { $Sync.Log.Enqueue(('{0:HH:mm:ss}  {1}' -f (Get-Date), $Text)) }
function Set-Step([string]$Status, [int]$Step, [int]$Steps) { $Sync.Status = $Status; $Sync.Step = $Step; $Sync.Steps = $Steps }
function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N0} MB' -f ($Bytes / 1MB) }
    if ($Bytes -gt 0)   { return '{0:N0} KB' -f [Math]::Max(1, $Bytes / 1KB) }
    return 'Empty'
}

# --- registry
function Open-Hive([string]$Path) {
    $hive = [Microsoft.Win32.RegistryHive]::LocalMachine
    if ($Path.StartsWith('HKCU:')) { $hive = [Microsoft.Win32.RegistryHive]::CurrentUser }
    [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Registry64)
}
function Get-Reg([string]$Path, [string]$Name) {
    $out = @{ Exists = $false; Value = $null; Kind = $null }
    $hive = Open-Hive $Path
    try {
        $key = $hive.OpenSubKey($Path.Substring(6))
        if ($key) {
            if (@($key.GetValueNames()) -contains $Name) {
                $out.Exists = $true
                $out.Value  = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                $out.Kind   = $key.GetValueKind($Name).ToString()
            }
            $key.Close()
        }
    } finally { $hive.Close() }
    $out
}
function Set-Reg([string]$Path, [string]$Name, $Value, [string]$Kind) {
    switch ($Kind) {
        'DWord'  { $Value = [int]$Value }
        'QWord'  { $Value = [long]$Value }
        'Binary' { $Value = [byte[]]$Value }
        'MultiString' { $Value = [string[]]$Value }
        default  { $Value = [string]$Value }
    }
    $hive = Open-Hive $Path
    try {
        $key = $hive.CreateSubKey($Path.Substring(6))
        $key.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Kind)
        $key.Close()
    } finally { $hive.Close() }
}
function Remove-Reg([string]$Path, [string]$Name) {
    $hive = Open-Hive $Path
    try {
        $key = $hive.OpenSubKey($Path.Substring(6), $true)
        if ($key) { $key.DeleteValue($Name, $false); $key.Close() }
    } finally { $hive.Close() }
}
# The topmost key on this path that does not exist yet, so undo can tidy up after itself.
function Get-FirstMissingKey([string]$Path) {
    $hive = Open-Hive $Path
    try {
        $soFar = ''
        foreach ($part in $Path.Substring(6).Split('\')) {
            $soFar = ($soFar + '\' + $part).TrimStart('\')
            $key = $hive.OpenSubKey($soFar)
            if (-not $key) { return $Path.Substring(0, 6) + $soFar }
            $key.Close()
        }
    } finally { $hive.Close() }
    return $null
}
function Remove-EmptyKeys([string]$Path, [string]$UpTo) {
    $hive = Open-Hive $Path
    try {
        $current = $Path.Substring(6); $stop = $UpTo.Substring(6)
        while ($current.Length -ge $stop.Length) {
            $key = $hive.OpenSubKey($current)
            if ($key) {
                $inUse = ($key.ValueCount + $key.SubKeyCount) -gt 0
                $key.Close()
                if ($inUse) { return }
                $hive.DeleteSubKey($current, $false)
            }
            $cut = $current.LastIndexOf('\')
            if ($cut -lt 0) { return }
            $current = $current.Substring(0, $cut)
        }
    } finally { $hive.Close() }
}

# --- original settings, saved before a tweak changes anything
function Read-Backup {
    $map = @{}
    if (Test-Path -LiteralPath $BackupFile) {
        try {
            $json = [IO.File]::ReadAllText($BackupFile) | ConvertFrom-Json -ErrorAction Stop
            foreach ($p in $json.PSObject.Properties) { $map[$p.Name] = $p.Value }
        } catch {
            $copy = "$BackupFile.damaged-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
            Move-Item -LiteralPath $BackupFile -Destination $copy -Force
            Write-Log "The saved original settings could not be read, so they were set aside as $copy. Undo will use the Windows defaults."
        }
    }
    $map
}
function Save-Backup([hashtable]$Map) {
    $tmp = "$BackupFile.tmp"
    [IO.File]::WriteAllText($tmp, ($Map | ConvertTo-Json -Depth 8))
    Move-Item -LiteralPath $tmp -Destination $BackupFile -Force
}

# --- tweaks
$HighPlan     = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$UltimateBase = 'e9a42b02-d5df-448d-aa00-03f14749eb61'   # hidden template that ships with Windows
$UltimatePlan = '7d3c1e52-94ab-4f0e-8c66-2b90d5a1f3e7'   # our own copy, so undo can delete exactly this one
$BalancedPlan = '381b4222-f694-41f0-9685-ff5bb260df2e'
$PowerKey     = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power'

function Invoke-Tool([string]$Exe, [string[]]$Arguments) {
    $text = & $Exe @Arguments 2>&1 | Out-String
    if ($LASTEXITCODE -notin 0, 3010) { throw ("$([IO.Path]::GetFileName($Exe)) reported: " + $text.Trim()) }
}
function Test-RegOn($Tweak) {
    foreach ($r in @($Tweak.Reg)) {
        if (-not $r) { continue }
        $now = Get-Reg $r.Path $r.Name
        if (-not $now.Exists) { if ($null -eq $r.Missing -or "$($r.Missing)" -ne "$($r.Value)") { return $false } }
        elseif ("$($now.Value)" -ne "$($r.Value)") { return $false }
    }
    return $true
}
function Test-Tweak($Tweak) {
    if (-not (Test-RegOn $Tweak)) { return $false }
    foreach ($s in @($Tweak.Services)) {
        if (-not $s) { continue }
        $start = Get-Reg "HKLM:\SYSTEM\CurrentControlSet\Services\$s" 'Start'
        if ($start.Exists -and $start.Value -ne 4) { return $false }
    }
    switch ($Tweak.Special) {
        'MaxRefresh' { return -not (@([GlintGraphics]::Displays()) | Where-Object { $_.Now -lt $_.Max }) }
        'PowerPlan' { return (Get-Reg "$PowerKey\User\PowerSchemes" 'ActivePowerScheme').Value -eq $HighPlan }
        'UltimatePlan' {
            # other tools add their own copy under a random id, so go by name as well
            $active = "$((Get-Reg "$PowerKey\User\PowerSchemes" 'ActivePowerScheme').Value)"
            return $active -in $UltimatePlan, $UltimateBase -or "$((Get-Reg "$PowerKey\User\PowerSchemes\$active" 'FriendlyName').Value)" -match 'Ultimate Performance'
        }
        'Hibernate' { $h = Get-Reg $PowerKey 'HibernateEnabled'; return ($h.Exists -and $h.Value -eq 0) }
    }
    return $true
}
function Get-Original($Tweak) {
    $reg = @(foreach ($r in @($Tweak.Reg)) {
        if (-not $r) { continue }
        $now = Get-Reg $r.Path $r.Name
        @{ Path = $r.Path; Name = $r.Name; Exists = $now.Exists; Value = $now.Value; Kind = $now.Kind; NewKey = (Get-FirstMissingKey $r.Path) }
    })
    $svc = @(foreach ($s in @($Tweak.Services)) {
        if (-not $s) { continue }
        $key = "HKLM:\SYSTEM\CurrentControlSet\Services\$s"
        $start = Get-Reg $key 'Start'
        if ($start.Exists) {
            $live = Get-Service -Name $s -ErrorAction SilentlyContinue
            @{ Name = $s; Start = $start.Value; Delayed = ((Get-Reg $key 'DelayedAutostart').Value -eq 1); Running = ("$($live.Status)" -eq 'Running') }
        }
    })
    @{ Reg = $reg; Services = $svc; PowerPlan = "$((Get-Reg "$PowerKey\User\PowerSchemes" 'ActivePowerScheme').Value)" }
}
# If an older record exists, keep it only for values this app set and nobody has changed since.
function Merge-Original($Tweak, $Old, $New) {
    if (-not $Old) { return $New }
    $New.Reg = @(foreach ($n in $New.Reg) {
        $target = $Tweak.Reg | Where-Object { $_.Path -eq $n.Path -and $_.Name -eq $n.Name } | Select-Object -First 1
        $was = @($Old.Reg) | Where-Object { $_.Path -eq $n.Path -and $_.Name -eq $n.Name } | Select-Object -First 1
        if ($was -and $n.Exists -and "$($n.Value)" -eq "$($target.Value)") { $was } else { $n }
    })
    $New.Services = @(foreach ($n in $New.Services) {
        $was = @($Old.Services) | Where-Object { $_.Name -eq $n.Name } | Select-Object -First 1
        if ($was -and $n.Start -eq 4) { $was } else { if ($was -and $was.Running) { $n.Running = $true }; $n }
    })
    $New
}
function Enable-Tweak($Tweak) {
    foreach ($r in @($Tweak.Reg)) { if ($r) { Set-Reg $r.Path $r.Name $r.Value $r.Type } }
    foreach ($s in @($Tweak.Services)) {
        if (-not $s -or -not (Get-Service -Name $s -ErrorAction SilentlyContinue)) { continue }
        Set-Service -Name $s -StartupType Disabled -ErrorAction Stop
        Stop-Service -Name $s -Force -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
    }
    switch ($Tweak.Special) {
        'PowerPlan' {
            try { Invoke-Tool 'powercfg.exe' @('/setactive', $HighPlan) }
            catch { throw 'This PC does not offer the High performance plan. Many newer laptops hide it.' }
        }
        'UltimatePlan' {
            if ((& powercfg.exe /list | Out-String) -notmatch $UltimatePlan) { Invoke-Tool 'powercfg.exe' @('/duplicatescheme', $UltimateBase, $UltimatePlan) }
            Invoke-Tool 'powercfg.exe' @('/setactive', $UltimatePlan)
        }
        'Hibernate' { Invoke-Tool 'powercfg.exe' @('/hibernate', 'off') }
    }
}
function Disable-Tweak($Tweak, $Original) {
    # Without a saved original (someone else set it), fall back to the Windows default.
    foreach ($r in @($Tweak.Reg)) {
        if (-not $r) { continue }
        $was = $null
        if ($Original) { $was = @($Original.Reg) | Where-Object { $_.Path -eq $r.Path -and $_.Name -eq $r.Name } | Select-Object -First 1 }
        if ($was -and $was.Exists)               { Set-Reg $r.Path $r.Name $was.Value $was.Kind }
        elseif (-not $Original -and $null -ne $r.Default) { Set-Reg $r.Path $r.Name $r.Default $r.Type }
        else                                     { Remove-Reg $r.Path $r.Name }
    }
    foreach ($r in @($Tweak.Reg)) {
        if (-not $r) { continue }
        $upTo = $null
        if ($Original) { $upTo = @($Original.Reg) | Where-Object { $_.Path -eq $r.Path } | ForEach-Object { $_.NewKey } | Select-Object -First 1 }
        elseif ($r.Path -like '*\InprocServer32') { $upTo = $r.Path.Substring(0, $r.Path.LastIndexOf('\')) }
        if ($upTo) { Remove-EmptyKeys $r.Path $upTo }
    }
    foreach ($s in @($Tweak.Services)) {
        if (-not $s -or -not (Get-Service -Name $s -ErrorAction SilentlyContinue)) { continue }
        $was = $null
        if ($Original) { $was = @($Original.Services) | Where-Object { $_.Name -eq $s } | Select-Object -First 1 }
        $mode = 'auto'
        if ($was) { $mode = switch ([int]$was.Start) { 2 { if ($was.Delayed) { 'delayed-auto' } else { 'auto' } } 3 { 'demand' } 4 { 'disabled' } default { 'demand' } } }
        Invoke-Tool 'sc.exe' @('config', $s, 'start=', $mode)
        if (-not $was -or $was.Running) { Start-Service -Name $s -ErrorAction SilentlyContinue }
    }
    switch ($Tweak.Special) {
        'PowerPlan' {
            $plan = $BalancedPlan
            if ($Original -and $Original.PowerPlan -and $Original.PowerPlan -ne $HighPlan) { $plan = $Original.PowerPlan }
            Invoke-Tool 'powercfg.exe' @('/setactive', $plan)
        }
        'UltimatePlan' {
            $plan = $BalancedPlan
            if ($Original -and $Original.PowerPlan -and $Original.PowerPlan -notin $UltimatePlan, $UltimateBase) { $plan = $Original.PowerPlan }
            Invoke-Tool 'powercfg.exe' @('/setactive', $plan)
            if ((& powercfg.exe /list | Out-String) -match $UltimatePlan) { Invoke-Tool 'powercfg.exe' @('/delete', $UltimatePlan) }
        }
        'Hibernate' { Invoke-Tool 'powercfg.exe' @('/hibernate', 'on') }
    }
}
function Get-LastPoint { $n = 0; try { $n = [int](Get-ComputerRestorePoint -ErrorAction Stop | Measure-Object SequenceNumber -Maximum).Maximum } catch { }; $n }
function New-SafetyPoint {
    Write-Log 'Creating a restore point. This can take a minute.'
    # Windows normally allows one a day. Lift that for this one, then put the setting back.
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'; $name = 'SystemRestorePointCreationFrequency'
    $was = Get-Reg $key $name
    $before = Get-LastPoint
    $make = { Checkpoint-Computer -Description "Before $AppName changes" -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningAction SilentlyContinue }
    try {
        Set-Reg $key $name 0 'DWord'
        try { & $make }
        catch {
            Write-Log "System Protection looks switched off. Turning it on for drive $env:SystemDrive"
            Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
            & $make
        }
    } finally { if ($was.Exists) { Set-Reg $key $name $was.Value $was.Kind } else { Remove-Reg $key $name } }
    if ((Get-LastPoint) -le $before) { throw 'Windows reported success but no new restore point appeared.' }
    Write-Log 'Restore point created.'
}

# All refresh rate changes go through here, one monitor at a time.
# $Change.Rates: device -> Hz to try (not saved until confirmed). $Change.Before: rates to return to. Neither: On = every monitor
# to its own top speed, Off = back to the record. $Change.Keep: save whatever the remaining monitors run at now.
function Set-Monitors($Change, [hashtable]$Backup) {
    $all = @([GlintGraphics]::Displays()); $before = @($all | ForEach-Object { @{ Device = $_.Device; Hz = $_.Now } }); $saved = $Backup['MaxRefresh']
    $name = { param($d) if ($d.Main) { 'Main monitor' } else { "Monitor $($d.Device.TrimStart('\', '.') -replace 'DISPLAY', '')" } }
    if ($Change.On -and -not $Change.Before) {
        $record = @(); if ($saved) { $record = @($saved.Displays) }
        $known = @($record | ForEach-Object { $_.Device })
        $Backup['MaxRefresh'] = @{ Displays = @($record + @($before | Where-Object { $known -notcontains $_.Device })) }; Save-Backup $Backup
        try {
            foreach ($d in $all) {
                $hz = $d.Max; if ($Change.Rates) { $hz = $Change.Rates[$d.Device] }
                if ($hz -and $hz -ne $d.Now) { [GlintGraphics]::SetRate($d.Device, [int]$hz, $false); Write-Log "$(& $name $d): $($d.Now) Hz to $hz Hz" }
            }
        } catch {
            $why = $_; [GlintGraphics]::ReloadSaved()
            if ($saved) { $Backup['MaxRefresh'] = $saved } else { $Backup.Remove('MaxRefresh') }; Save-Backup $Backup
            throw $why
        }
    } else {
        $goal = @(); if ($Change.Before) { $goal = @($Change.Before) } elseif ($saved) { $goal = @($saved.Displays) }
        if (-not $goal.Count) { throw 'This app did not change the refresh rate. To run slower, pick a rate in Windows Settings > System > Display > Advanced display.' }
        if (-not $saved) { $Backup['MaxRefresh'] = @{ Displays = $before }; Save-Backup $Backup }
        $bad = $null
        foreach ($d in $all) {
            $old = $goal | Where-Object { $_.Device -eq $d.Device } | Select-Object -First 1
            # one monitor failing must not stop the others going back
            try {
                if ($old) { [GlintGraphics]::SetRate($d.Device, [int]$old.Hz, $true); if ([int]$old.Hz -ne $d.Now) { Write-Log "$(& $name $d): back to $($old.Hz) Hz" } }
                elseif ($Change.Keep) { [GlintGraphics]::SetRate($d.Device, $d.Now, $true); Write-Log "$(& $name $d): $($d.Now) Hz saved" }
            } catch { $bad = $_ }
        }
        if ($bad) { throw $bad }
    }
    if ($Backup['MaxRefresh']) {
        $now = @{}; foreach ($d in [GlintGraphics]::Displays()) { $now[$d.Device] = $d.Now }
        if (-not (@($Backup['MaxRefresh'].Displays) | Where-Object { $now.ContainsKey($_.Device) -and $now[$_.Device] -ne [int]$_.Hz })) { $Backup.Remove('MaxRefresh'); Save-Backup $Backup }
    }
    return $before
}
function Invoke-KeepRates { foreach ($d in [GlintGraphics]::Displays()) { [GlintGraphics]::SetRate($d.Device, $d.Now, $true) }; Write-Log 'New refresh rate saved' }

# --- jobs: each runs on the background thread and returns one result object
# All NVIDIA changes go through here. The record holds every setting on the page as it was before the app's first change.
# $Change.Nv: list of (id, value) to write. $Change.Before: exact state to return to. Neither: return to the record.
function Get-NvState { @([GlintGraphics]::NvRead($NvidiaIds) | ForEach-Object { @{ Id = $_.Id; User = $_.User; Value = $_.Value } }) }
function Set-Nvidia($Change, [hashtable]$Backup) {
    $before = @(Get-NvState); $saved = $Backup['NvidiaMax']
    if ($Change.Nv) {
        $record = @(); if ($saved) { $record = @($saved.Nv) }
        $known = @($record | ForEach-Object { [uint32]$_.Id })
        $record += @($before | Where-Object { $known -notcontains $_.Id })
        $Backup['NvidiaMax'] = @{ Nv = $record }; Save-Backup $Backup
        $ids = [uint32[]]@($Change.Nv | ForEach-Object { $_[0] }); $values = [uint32[]]@($Change.Nv | ForEach-Object { $_[1] }); $reset = New-Object bool[] $ids.Count
    } else {
        $goal = @(); if ($Change.Before) { $goal = @($Change.Before) } elseif ($saved) { $goal = @($saved.Nv) }
        if (-not $goal.Count) { return $before }
        # undoing a "put back": this moment is the original state again, so record it first
        if (-not $saved) { $Backup['NvidiaMax'] = @{ Nv = $before }; Save-Backup $Backup }
        $ids = [uint32[]]@($goal | ForEach-Object { $_.Id }); $values = [uint32[]]@($goal | ForEach-Object { if ($_.User) { $_.Value } else { 0 } }); $reset = [bool[]]@($goal | ForEach-Object { -not $_.User })
    }
    try { $no = @([GlintGraphics]::NvWrite($ids, $values, $reset)) }
    catch { if ($saved) { $Backup['NvidiaMax'] = $saved } else { $Backup.Remove('NvidiaMax') }; Save-Backup $Backup; throw }
    if ($no.Count) { Write-Log "Skipped $($no.Count) NVIDIA option(s) this driver does not support" }
    # nothing left to put back? then forget the record
    if ($Backup['NvidiaMax']) {
        $now = @{}; foreach ($n in (Get-NvState)) { $now[[uint32]$n.Id] = $n }
        $same = $true
        foreach ($n in $Backup['NvidiaMax'].Nv) { $have = $now[[uint32]$n.Id]; if ($have.User -ne $n.User -or ($n.User -and [uint32]$have.Value -ne [uint32]$n.Value)) { $same = $false } }
        if ($same) { $Backup.Remove('NvidiaMax'); Save-Backup $Backup }
    }
    return $before
}
function Update-Live {
    try {
        $read = { param($path, $name, $default) $v = "$((Get-Reg $path $name).Value)"; if ($v -match '^\d{1,6}$') { [int]$v } else { $default } }
        $m = 'HKCU:\Control Panel\Mouse'
        [GlintNative]::GoLive([int[]]@((& $read $m 'MouseThreshold1' 6), (& $read $m 'MouseThreshold2' 10), (& $read $m 'MouseSpeed' 1)), (& $read 'HKCU:\Control Panel\Desktop' 'MenuShowDelay' 400),
            (& $read 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' 1), (& $read 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags' 510))
    } catch { Write-Log "Saved, but Windows may need a sign-out to show it: $($_.Exception.GetBaseException().Message)" }
}
# Switches one tweak and keeps the record of how the PC was before the app first touched it.
# WasOn: the owner had this set already, so "off" means the Windows default and going back means "on".
function Set-Tweak($Tweak, [bool]$On, [hashtable]$Backup) {
    $id = $Tweak.Id; $saved = $Backup[$id]
    $before = Get-Original $Tweak
    try {
        if ($On -and $saved -and $saved.WasOn) { Disable-Tweak $Tweak $saved; $Backup.Remove($id); Save-Backup $Backup }
        elseif ($On) {
            $Backup[$id] = Merge-Original $Tweak $saved $before; Save-Backup $Backup     # saved first, changed second
            Enable-Tweak $Tweak
        }
        elseif ($saved -and -not $saved.WasOn) {
            Disable-Tweak $Tweak $saved
            if ($Tweak.Reg -and -not $Tweak.Services -and -not $Tweak.Special -and (Test-RegOn $Tweak)) {
                # it was on to begin with, so putting it back is not the same as off. Turn it off for real.
                if ($saved -is [hashtable]) { $saved.WasOn = $true } else { $saved | Add-Member -NotePropertyName WasOn -NotePropertyValue $true -Force }
                Save-Backup $Backup; Disable-Tweak $Tweak $null
            } else { $Backup.Remove($id); Save-Backup $Backup }
        }
        else {
            if (-not $saved) { $before.WasOn = $true; $Backup[$id] = $before; Save-Backup $Backup }
            Disable-Tweak $Tweak $null
        }
        Write-Log "$(if ($On) { 'On' } else { 'Off' }): $($Tweak.Name)"
    } catch {
        # put this tweak back to how it was a moment ago, and the record with it
        $why = $_
        try { Disable-Tweak $Tweak $before; if ($saved) { $Backup[$id] = $saved } else { $Backup.Remove($id) }; Save-Backup $Backup }
        catch { Write-Log "Could not roll back $($Tweak.Name): $($_.Exception.GetBaseException().Message)" }
        throw $why
    }
}
function Invoke-UndoAllJob {
    Set-Step 'Creating a restore point' 0 0
    # undoing is the safe direction, so carry on even if Windows cannot make one
    try { New-SafetyPoint } catch { Write-Log "Restore point failed: $($_.Exception.Message). Undoing anyway." }
    $backup = Read-Backup; $ids = @($backup.Keys); $i = 0; $done = 0; $failed = 0; $after = @()
    foreach ($id in $ids) {
        $t = $Tweaks | Where-Object { $_.Id -eq $id }
        if (-not $t) { continue }
        $i++; Set-Step "Undoing $($t.Name)" $i $ids.Count
        try {
            if ($id -eq 'NvidiaMax') { [void](Set-Nvidia @{ On = $false } $backup) } elseif ($id -eq 'MaxRefresh') { [void](Set-Monitors @{ On = $false } $backup) } else { Disable-Tweak $t $backup[$id] }
            $backup.Remove($id); Save-Backup $backup; $done++; if ($t.After) { $after += $t.After }; Write-Log "Undone: $($t.Name)" }
        catch { $failed++; Write-Log "Failed to undo: $($t.Name). $($_.Exception.GetBaseException().Message)" }
    }
    Update-Live
    $msg = 'Everything this app changed is back how it was.'
    if ($failed) { $msg = "$done put back, $failed failed. See Activity, then try again." }
    [pscustomobject]@{ Message = $msg; After = @($after | Select-Object -Unique); Failed = $failed }
}
function Invoke-TweakJob($Changes, $RestorePoint, $Undoing) {
    if ($RestorePoint) {
        Set-Step 'Creating a restore point' 0 0
        try { New-SafetyPoint }
        catch {
            Write-Log "Restore point failed: $($_.Exception.Message)"
            return [pscustomobject]@{ Message = 'No changes made, because Windows could not create a restore point.'; After = @(); Failed = 1; NoPoint = $true }
        }
    }
    $done = 0; $failed = 0; $after = @(); $undo = @(); $trial = $false; $live = $false; $i = 0
    $backup = Read-Backup
    # switch things off first, so swapping one power plan for the other ends on the right one
    foreach ($c in @(@($Changes | Where-Object { -not $_.On }) + @($Changes | Where-Object { $_.On }))) {
        if ($Sync.Cancel) { Write-Log 'Stopped. Remaining changes were not made.'; break }
        $t = $Tweaks | Where-Object { $_.Id -eq $c.Id }
        $i++; Set-Step $t.Name $i @($Changes).Count
        try {
            if ($c.Id -eq 'NvidiaMax') {
                $was = Set-Nvidia $c $backup
                $undo += @{ Id = $c.Id; On = -not $c.On; Before = $was; Lines = @('back to how it was') }
                foreach ($l in @($c.Lines)) { if ($l) { Write-Log "NVIDIA: $l" } }
            } elseif ($c.Id -eq 'MaxRefresh') {
                $was = Set-Monitors $c $backup
                $undo += @{ Id = $c.Id; On = -not $c.On; Before = $was }
            } else {
                Set-Tweak $t $c.On $backup
                $undo += @{ Id = $t.Id; On = -not $c.On }
            }
            $done++
            if ($t.Live) { $live = $true }
            if ($c.Id -eq 'MaxRefresh' -and $c.On -and -not $c.Before) { $trial = $true }
            if ($t.After) { $after += $t.After }
        } catch {
            $failed++
            Write-Log "Failed: $($t.Name). $($_.Exception.GetBaseException().Message)"
        }
    }
    if ($live) { Update-Live }
    $word = 'changes'; if ($done -eq 1) { $word = 'change' }
    $verb = 'applied'; if ($Undoing) { $verb = 'undone' }
    $msg = "$done $word $verb."
    $nvidia = @($Changes | Where-Object { $_.Id -eq 'NvidiaMax' })
    if (-not $nvidia.Count -and @($Changes).Count -eq 1 -and $Changes[0].Id -eq 'MaxRefresh' -and -not $failed) { $msg = if ($Changes[0].Keep) { 'Main monitor kept at the new speed. The other one is back how it was.' } elseif ($Changes[0].On) { 'New refresh rate saved.' } else { 'Refresh rates are back how they were.' } }
    elseif ($nvidia.Count -and @($Changes).Count -le 2 -and -not $failed) { $msg = if ($nvidia[0].On) { if ($nvidia[0].Best) { 'Your NVIDIA card is set for maximum FPS.' } else { 'Your NVIDIA settings are saved.' } } else { 'Your NVIDIA settings are back how they were.' } }
    if ($failed) { $msg += " $failed failed, see Activity." }
    [pscustomobject]@{ Message = $msg; After = @($after | Select-Object -Unique); Failed = $failed; Undo = $undo; Trial = $trial }
}

function Invoke-Winget([string[]]$Arguments) {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        throw 'winget is missing. Install "App Installer" from the Microsoft Store, then try again.'
    }
    & winget.exe @Arguments 2>&1 | ForEach-Object {
        $line = "$_".Trim()
        # keep real messages, drop progress bars and spinners
        if ($line.Length -gt 3 -and $line -match '[A-Za-z]{3}' -and $line -notmatch '\d\s?[KMG]?B\s*/') { Write-Log "  $line" }
    }
    $script:WingetCode = $LASTEXITCODE
}
function Invoke-InstallJob($Wanted) {
    $done = 0; $failed = 0; $i = 0; $after = @()
    foreach ($a in $Wanted) {
        if ($Sync.Cancel) { Write-Log 'Stopped. Remaining apps were not installed.'; break }
        $i++; Set-Step "Installing $($a.Name)" $i @($Wanted).Count
        Write-Log "Installing $($a.Name)"
        Invoke-Winget @('install', '--id', $a.Id, '--exact', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
        # 0x8A15002B: nothing newer available. 0x8A150061: already installed.
        # 0x8A150109: installed, wants a restart.
        if ($WingetCode -in 0, -1978335189, -1978335135, -1978334967) { $done++; if ($WingetCode -eq -1978334967) { $after = @('Restart') } } else { $failed++; Write-Log ("Failed: $($a.Name) (winget code 0x{0:X8})" -f $WingetCode) }
    }
    $word = 'apps are'; if ($done -eq 1) { $word = 'app is' }
    $msg = "$done $word installed and up to date."
    if ($failed) { $msg += " $failed failed, see Activity." }
    [pscustomobject]@{ Message = $msg; After = $after; Failed = $failed }
}
function Get-InstalledIds($Ids) {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { return }
    $text = & winget.exe list --source winget --accept-source-agreements --disable-interactivity 2>$null | Out-String
    foreach ($id in $Ids) { if ($text -match ('(?m)\s' + [regex]::Escape($id) + '(\s|$)')) { $id } }
}
function Invoke-UpgradeJob {
    Set-Step 'Updating your apps' 0 0
    Write-Log 'Updating every app winget knows about'
    Invoke-Winget @('upgrade', '--all', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($WingetCode -in 0, -1978335189) { return [pscustomobject]@{ Message = 'Your apps are up to date.'; After = @(); Failed = 0 } }
    [pscustomobject]@{ Message = 'Some apps could not be updated, see Activity.'; After = @(); Failed = 1 }
}
function Get-RemovableApps($Names) {
    $have = Get-AppxPackage | ForEach-Object { $_.Name }
    foreach ($n in $Names) { if ($have -contains $n) { $n } }
}
function Invoke-RemoveJob($Wanted) {
    $done = 0; $failed = 0; $i = 0
    foreach ($a in $Wanted) {
        if ($Sync.Cancel) { Write-Log 'Stopped. Remaining apps were not removed.'; break }
        $i++; Set-Step "Removing $($a.Name)" $i @($Wanted).Count
        try {
            Get-AppxPackage -Name $a.Id | Remove-AppxPackage -ErrorAction Stop
            $done++; Write-Log "Removed $($a.Name)"
        } catch { $failed++; Write-Log "Failed: $($a.Name). $($_.Exception.Message)" }
    }
    $word = 'apps'; if ($done -eq 1) { $word = 'app' }
    $msg = "$done $word removed."
    if ($failed) { $msg += " $failed failed, see Activity." }
    [pscustomobject]@{ Message = $msg; After = @(); Failed = $failed }
}
function Get-CleanSizes {
    foreach ($t in $CleanTargets) {
        $bytes = 0L
        if ($t.Id -eq 'Recycle') { $bytes = [GlintNative]::BinSize() }
        elseif ($t.Id -eq 'WinSxS') { $bytes = -1L }
        else {
            try { foreach ($p in $t.Paths) { $bytes += [GlintNative]::Walk($p, $t.Hours, $false).Bytes } }
            catch { $bytes = -1L; Write-Log "Could not measure $($t.Name.ToLower()): $($_.Exception.GetBaseException().Message)" }
        }
        [pscustomobject]@{ Id = $t.Id; Bytes = $bytes }
    }
}
function Test-UpdatePending {
    foreach ($k in 'WindowsUpdate\Auto Update\RebootRequired', 'Component Based Servicing\RebootPending', 'Component Based Servicing\PackagesPending') {
        $base = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\'
        if (-not (Get-FirstMissingKey ($base + $k))) { return $true }
    }
    return [bool](Get-Process TiWorker, TrustedInstaller -ErrorAction SilentlyContinue)
}
function Invoke-CleanJob($Ids) {
    $freed = 0L; $failed = 0; $i = 0
    foreach ($id in $Ids) {
        if ($Sync.Cancel) { Write-Log 'Stopped.'; break }
        $t = $CleanTargets | Where-Object { $_.Id -eq $id }
        $i++; Set-Step "Cleaning $($t.Name.ToLower())" $i @($Ids).Count
        try {
            $got = 0L; $skipped = 0
            if ($id -eq 'Recycle') { $got = [GlintNative]::BinSize(); if ($got) { Clear-RecycleBin -Force -ErrorAction Stop } }
            elseif ($id -eq 'WinSxS') { Invoke-Tool 'dism.exe' @('/Online', '/Cleanup-Image', '/StartComponentCleanup') }
            else {
                $stopped = @()
                if ($id -eq 'Updates') {
                    if (Test-UpdatePending) { throw 'Windows is part-way through an update. Restart the PC, then clean up.' }
                    $stopped = @(Get-Service wuauserv, bits -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' })
                }
                try {
                    if ($stopped) { $stopped | Stop-Service -Force -ErrorAction Stop -WarningAction SilentlyContinue }
                    foreach ($p in $t.Paths) { $w = [GlintNative]::Walk($p, $t.Hours, $true); $got += $w.Bytes; $skipped += $w.Skipped } }
                finally { $stopped | Start-Service -ErrorAction SilentlyContinue }
            }
            $freed += $got
            $line = "Cleaned $($t.Name.ToLower())"
            if ($got) { $line += ": $(Format-Size $got)" }
            if ($skipped) { $line += ", $skipped in use and left alone" }
            Write-Log $line
        } catch { $failed++; Write-Log "Failed: $($t.Name). $($_.Exception.Message)" }
    }
    $msg = 'Clean-up finished.'
    if ($freed) { $msg = "Freed $(Format-Size $freed)." }
    if ($failed) { $msg += " $failed failed, see Activity." }
    [pscustomobject]@{ Message = $msg; After = @(); Failed = $failed }
}
function Invoke-RepairJob {
    foreach ($step in @(@{ Text = 'Checking the Windows image'; Exe = 'dism.exe'; Args = @('/Online', '/Cleanup-Image', '/RestoreHealth') }, @{ Text = 'Checking system files'; Exe = 'sfc.exe'; Args = @('/scannow') })) {
        if ($Sync.Cancel) { break }
        Set-Step $step.Text 0 0
        Write-Log "$($step.Text). This can take 10 minutes or more."
        $toolArgs = $step.Args
        & $step.Exe @toolArgs 2>&1 | ForEach-Object {
            $line = ("$_" -replace "`0", '').Trim()   # sfc writes UTF-16
            if ($line -and $line -notmatch '%') { Write-Log "  $line" }
        }
    }
    [pscustomobject]@{ Message = 'Repair check finished. The result is in Activity.'; After = @(); Failed = 0 }
}
function Invoke-DnsJob {
    Clear-DnsClientCache -ErrorAction Stop
    Write-Log 'DNS cache cleared'
    [pscustomobject]@{ Message = 'DNS cache cleared.'; After = @(); Failed = 0 }
}
function Invoke-RestorePointJob {
    Set-Step 'Creating a restore point' 0 0
    try { New-SafetyPoint } catch {
        Write-Log "Restore point failed: $($_.Exception.Message)"
        return [pscustomobject]@{ Message = 'Windows could not create a restore point. The reason is in Activity.'; After = @(); Failed = 1 }
    }
    [pscustomobject]@{ Message = 'Restore point created.'; After = @(); Failed = 0 }
}
function Get-PcInfo {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $drive = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
    $release = (Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'DisplayVersion').Value
    $up = (Get-Date) - $os.LastBootUpTime
    $gpu = @(Get-CimInstance Win32_VideoController | ForEach-Object { $_.Name } | Where-Object { $_ -notmatch 'Basic|Remote|Virtual' } | Select-Object -Unique)
    # If someone else's admin account was used to elevate, per-user tweaks would land in that account.
    $otherUser = $false
    try {
        $session = (Get-Process -Id $PID).SessionId
        $shell = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | Where-Object { $_.SessionId -eq $session } | Select-Object -First 1
        if ($shell) { $sid = (Invoke-CimMethod -InputObject $shell -MethodName GetOwnerSid).Sid; $otherUser = $sid -and $sid -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
    } catch { }
    $cpu = ("$((Get-CimInstance Win32_Processor | Select-Object -First 1).Name)" -replace '\((R|TM)\)', '' -replace '\s+(CPU|\d+-Core Processor|Processor)\b.*$', '' -replace '\s+', ' ').Trim()
    $name = ("$($os.Caption) $release" -replace '^Microsoft ', '').Trim()
    $running = if ($up.Days) { "$($up.Days) d $($up.Hours) h" } else { "$($up.Hours) h $($up.Minutes) min" }
    [pscustomobject]@{
        OtherUser = $otherUser
        Parts = @(
            $cpu
            (($gpu | Select-Object -First 1) -replace '^(NVIDIA|AMD|Intel\(R\)) ', '')
            $(if ($cs) { '{0:N0} GB memory' -f ($cs.TotalPhysicalMemory / 1GB) })
            $(if ($drive) { "$(Format-Size $drive.FreeSpace) free" })
        )
        Detail = "$name`nGraphics: $($gpu -join ', ')`nDrive $env:SystemDrive $(Format-Size $drive.FreeSpace) free of $(Format-Size $drive.Size)`nRunning for $running"
    }
}

# --- startup apps (same on/off flags Task Manager uses)
$ApprovedKey = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
function Get-StartupItems {
    $runs = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Flag = "HKCU:\$ApprovedKey\Run"; Scope = 'Your account' }
        @{ Path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'; Flag = "HKLM:\$ApprovedKey\Run"; Scope = 'All users' }
        @{ Path = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Flag = "HKLM:\$ApprovedKey\Run32"; Scope = 'All users' }
    )
    $items = @(foreach ($r in $runs) {
        $hive = Open-Hive $r.Path
        try {
            $key = $hive.OpenSubKey($r.Path.Substring(6))
            if ($key) { foreach ($n in $key.GetValueNames()) { if ($n) { @{ Name = $n; Label = $n; Command = "$($key.GetValue($n))"; Flag = $r.Flag; Scope = $r.Scope } } }; $key.Close() }
        } finally { $hive.Close() }
    })
    $folders = @(
        @{ Dir = [Environment]::GetFolderPath('Startup'); Flag = "HKCU:\$ApprovedKey\StartupFolder"; Scope = 'Your account' }
        @{ Dir = [Environment]::GetFolderPath('CommonStartup'); Flag = "HKLM:\$ApprovedKey\StartupFolder"; Scope = 'All users' }
    )
    $items += @(foreach ($f in $folders) {
        if (-not $f.Dir -or -not (Test-Path -LiteralPath $f.Dir)) { continue }
        Get-ChildItem -LiteralPath $f.Dir -File | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object {
            @{ Name = $_.Name; Label = $_.BaseName; Command = $_.FullName; Flag = $f.Flag; Scope = $f.Scope }
        }
    })
    foreach ($i in ($items | Sort-Object { $_.Label })) {
        $flag = Get-Reg $i.Flag $i.Name
        $i.On = -not ($flag.Exists -and @($flag.Value).Count -gt 0 -and ($flag.Value[0] -band 1))
        $i
    }
}
function Set-StartupItem($Item, [bool]$On) {
    $bytes = New-Object byte[] 12
    if ($On) { $bytes[0] = 2 }
    else { $bytes[0] = 3; [BitConverter]::GetBytes([DateTime]::UtcNow.ToFileTimeUtc()).CopyTo($bytes, 4) }
    Set-Reg $Item.Flag $Item.Name $bytes 'Binary'
}
# endregion

# region 3. Interface -------------------------------------------------------
# Draws one pane of glass: soft fill, a shaded top lip, and light caught in the lower rim.
# Used in the XAML below as @glass(corner radius, rim depth, clear|blue|solid, shadow 0-100).
function Get-Glass([int]$Radius, [int]$Depth, [string]$Kind, [int]$Shadow) {
    $grad = { param($stops) '<LinearGradientBrush StartPoint="0,0" EndPoint="0,1">' + (-join ($stops | ForEach-Object { '<GradientStop Offset="{0}" Color="{1}"/>' -f $_[0], $_[1] })) + '</LinearGradientBrush>' }
    $fill = switch ($Kind) {
        'blue'  { @(@('0', '#E83B8DFF'), @('0.5', '#E01F6BF0'), @('1', '#F05FA9FF')) }
        'solid' { @(@('0', '#F4384B57'), @('0.8', '#F42A3A45'), @('1', '#F44C606C')) }
        default { @(@('0', '#2A8FA6B2'), @('0.12', '#20A9BECA'), @('0.5', '#1AB4C8D3'), @('0.86', '#2ACFE0EA'), @('1', '#3CE6F2F8')) }
    }
    $out = ''
    if ($Shadow) { $out += '<Border Margin="3,8,3,-6" CornerRadius="{0}" Background="#{1:X2}060B10" IsHitTestVisible="False"><Border.Effect><BlurEffect Radius="22"/></Border.Effect></Border>' -f $Radius, [int]($Shadow * 0.6) }
    $out += '<Border CornerRadius="{0}"><Border.Background>{1}</Border.Background></Border>' -f $Radius, (& $grad $fill)
    for ($i = 0; $i -lt $Depth; $i++) {
        $k = [Math]::Pow(1 - $i / $Depth, 2.1)
        $rim = & $grad @(@('0', ('#{0:X2}FFFFFF' -f [int](74 * $k))), @('0.3', ('#{0:X2}FFFFFF' -f [int](19 * $k))), @('0.72', ('#{0:X2}FFFFFF' -f [int](42 * $k))), @('1', ('#{0:X2}FFFFFF' -f [int](164 * $k))))
        $out += '<Border Margin="{0}" CornerRadius="{1}" BorderThickness="1" IsHitTestVisible="False"><Border.BorderBrush>{2}</Border.BorderBrush></Border>' -f $i, [Math]::Max(1, $Radius - $i), $rim
    }
    $out
}

# Animations follow the "Animation effects" switch in Windows Settings, and stay off where the PC has no graphics acceleration.
$Motion = [Windows.SystemParameters]::ClientAreaAnimation -and ([Windows.Media.RenderCapability]::Tier -shr 16) -ge 1
# Writes a trigger that eases values there and back. Used in the XAML below as
# @when(property; part.what from to milliseconds, ...) where what is Opacity, X or Scale.
function Get-When([string]$Property, [string]$Moves) {
    $paths = @{ Opacity = @('Opacity'); X = @('(UIElement.RenderTransform).(TranslateTransform.X)'); Scale = @('(UIElement.RenderTransform).(ScaleTransform.ScaleX)', '(UIElement.RenderTransform).(ScaleTransform.ScaleY)'); Wide = @('(UIElement.RenderTransform).(ScaleTransform.ScaleX)') }
    $board = { param($to) '<BeginStoryboard><Storyboard>' + (-join ($Moves -split ',' | ForEach-Object {
        $part, $from, $end, $ms = $_.Trim() -split ' '; $name, $what = $part -split '\.'
        if (-not $Motion) { $ms = 0 }
        foreach ($path in $paths[$what]) { '<DoubleAnimation Storyboard.TargetName="{0}" Storyboard.TargetProperty="{1}" To="{2}" Duration="0:0:0.{3:000}"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>' -f $name, $path, $(if ($to) { $end } else { $from }), [int]$ms }
    })) + '</Storyboard></BeginStoryboard>' }
    '<Trigger Property="{0}" Value="True"><Trigger.EnterActions>{1}</Trigger.EnterActions><Trigger.ExitActions>{2}</Trigger.ExitActions></Trigger>' -f $Property, (& $board $true), (& $board $false)
}

$Layout = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="690" MinWidth="960" MinHeight="600"
        WindowStartupLocation="CenterScreen" Background="#24323C" Foreground="{DynamicResource Text}"
        FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="14.5" UseLayoutRounding="True" TextOptions.TextFormattingMode="Ideal">
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="40" ResizeBorderThickness="6" GlassFrameThickness="0,0,0,1" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>
  <Window.Resources>
    <SolidColorBrush x:Key="Text" Color="#FFFFFF"/>
    <SolidColorBrush x:Key="Muted" Color="#B9CAD3"/>
    <SolidColorBrush x:Key="Line" Color="#1CFFFFFF"/>
    <SolidColorBrush x:Key="Accent" Color="#6DB2FF"/>
    <SolidColorBrush x:Key="Warn" Color="#FFCB8A"/>
    <SolidColorBrush x:Key="Hover" Color="#14FFFFFF"/>

    <Style x:Key="Focus"><Setter Property="Control.Template"><Setter.Value><ControlTemplate>
      <Rectangle Margin="-3" RadiusX="14" RadiusY="14" Stroke="#FFFFFF" StrokeThickness="2"/>
    </ControlTemplate></Setter.Value></Setter></Style>
    <Style x:Key="H1" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe UI Variable Display, Segoe UI"/><Setter Property="FontSize" Value="24"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="H2" TargetType="TextBlock"><Setter Property="FontSize" Value="14"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="0,0,0,12"/></Style>
    <Style x:Key="Quiet" TargetType="TextBlock"><Setter Property="Foreground" Value="{DynamicResource Muted}"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="FontSize" Value="12.5"/></Style>
    <Style x:Key="Icon" TargetType="Path">
      <Setter Property="Stroke" Value="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Control}}"/><Setter Property="StrokeThickness" Value="1.4"/>
      <Setter Property="StrokeStartLineCap" Value="Round"/><Setter Property="StrokeEndLineCap" Value="Round"/><Setter Property="StrokeLineJoin" Value="Round"/>
      <Setter Property="Width" Value="16"/><Setter Property="Height" Value="16"/><Setter Property="Stretch" Value="Uniform"/>
    </Style>

    <Style x:Key="Tile" TargetType="ContentControl">
      <Setter Property="Focusable" Value="False"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContentControl"><Grid>@glass(26,7,clear,70)<ContentPresenter Margin="{TemplateBinding Padding}"/></Grid></ControlTemplate></Setter.Value></Setter>
    </Style>

    <Style x:Key="Primary" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFF"/><Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Height" Value="32"/><Setter Property="Padding" Value="20,0"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Grid x:Name="g" RenderTransformOrigin="0.5,0.5"><Grid.RenderTransform><ScaleTransform ScaleX="1" ScaleY="1"/></Grid.RenderTransform>@glass(16,5,blue,40)<ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/></Grid>
        <ControlTemplate.Triggers>
          @when(IsMouseOver; g.Opacity 1 0.86 140)
          @when(IsPressed; g.Scale 1 0.95 90)
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Plain" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource Muted}"/><Setter Property="FontSize" Value="13"/><Setter Property="Padding" Value="12,7"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="VerticalAlignment" Value="Center"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Grid x:Name="b" Background="Transparent" RenderTransformOrigin="0.5,0.5"><Grid.RenderTransform><ScaleTransform ScaleX="1" ScaleY="1"/></Grid.RenderTransform><Border x:Name="h" Background="{DynamicResource Hover}" CornerRadius="14" Opacity="0"/><ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/></Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{DynamicResource Text}"/></Trigger>
          @when(IsMouseOver; h.Opacity 0 1 140)
          @when(IsPressed; b.Scale 1 0.95 90)
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Link" TargetType="Button" BasedOn="{StaticResource Plain}"><Setter Property="Foreground" Value="{DynamicResource Accent}"/></Style>
    <Style x:Key="Caption" TargetType="Button">
      <Setter Property="Width" Value="40"/><Setter Property="Height" Value="36"/><Setter Property="Focusable" Value="False"/><Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Grid Background="Transparent"><Border x:Name="h" Background="#24FFFFFF" CornerRadius="12" Opacity="0"/><Path Data="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}" Stroke="#D5E1E8" StrokeThickness="1.1" HorizontalAlignment="Center" VerticalAlignment="Center"/></Grid>
        <ControlTemplate.Triggers>@when(IsMouseOver; h.Opacity 0 1 140)</ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>

    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="GroupName" Value="Nav"/><Setter Property="Height" Value="36"/><Setter Property="Margin" Value="0,0,0,8"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Foreground" Value="{DynamicResource Muted}"/><Setter Property="FontSize" Value="13.5"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Grid Background="Transparent">
          <StackPanel Orientation="Horizontal" Margin="15,0,0,0" VerticalAlignment="Center">
            <Path Style="{StaticResource Icon}" Data="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}" Stroke="{TemplateBinding Foreground}"/>
            <ContentPresenter Margin="13,0,0,0" VerticalAlignment="Center"/>
          </StackPanel></Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{DynamicResource Text}"/></Trigger>
          <Trigger Property="IsChecked" Value="True"><Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="FontWeight" Value="SemiBold"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Tab" TargetType="RadioButton">
      <Setter Property="GroupName" Value="Tab"/><Setter Property="Margin" Value="0,0,30,0"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{DynamicResource Muted}"/><Setter Property="FontSize" Value="14"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Background="Transparent"><ContentPresenter Margin="0,4,0,6"/><Border x:Name="u" Height="2" CornerRadius="1" Background="{DynamicResource Accent}" RenderTransformOrigin="0.5,0.5"><Border.RenderTransform><ScaleTransform ScaleX="0"/></Border.RenderTransform></Border></StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{DynamicResource Text}"/></Trigger>
          @when(IsChecked; u.Wide 0 1 200)
          <Trigger Property="IsChecked" Value="True"><Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="FontWeight" Value="SemiBold"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>

    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <Grid Width="42" Height="22" Background="Transparent">
          <Grid x:Name="off">@glass(11,3,clear,0)</Grid>
          <Grid x:Name="on" Opacity="0"><Border Margin="-3" CornerRadius="14" Background="#702A7BFF"><Border.Effect><BlurEffect Radius="16"/></Border.Effect></Border>@glass(11,3,blue,0)</Grid>
          <Ellipse x:Name="k" Width="16" Height="16" Fill="#F8FBFF" Opacity="0.68" HorizontalAlignment="Left" Margin="3,0"><Ellipse.RenderTransform><TranslateTransform/></Ellipse.RenderTransform></Ellipse>
        </Grid>
        <ControlTemplate.Triggers>
          @when(IsChecked; on.Opacity 0 1 180, off.Opacity 1 0 180, k.Opacity 0.68 1 180, k.X 0 20 180)
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Tick" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="FontSize" Value="13.5"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <Grid Background="Transparent"><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/></Grid.ColumnDefinitions>
          <Grid Width="18" Height="18" VerticalAlignment="Center">
            <Border CornerRadius="6" Background="#16FFFFFF" BorderBrush="#80FFFFFF" BorderThickness="1"/>
            <Grid x:Name="on" Opacity="0" RenderTransformOrigin="0.5,0.5"><Grid.RenderTransform><ScaleTransform ScaleX="0.6" ScaleY="0.6"/></Grid.RenderTransform>@glass(6,2,blue,0)<Path Data="M4.5,9 L8,12.3 L13.5,5.8" Stroke="#FFFFFF" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/></Grid>
          </Grid>
          <ContentPresenter Grid.Column="1" Margin="10,0,0,0" VerticalAlignment="Center"/>
        </Grid>
        <ControlTemplate.Triggers>@when(IsChecked; on.Opacity 0 1 130, on.Scale 0.6 1 160)</ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Input" TargetType="TextBox">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="CaretBrush" Value="#FFFFFF"/><Setter Property="FontSize" Value="13"/><Setter Property="Height" Value="32"/><Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="b" Background="#14FFFFFF" BorderBrush="#30FFFFFF" BorderThickness="1" CornerRadius="16" Padding="13,0">
          <Grid VerticalAlignment="Center"><TextBlock x:Name="p" Text="{TemplateBinding Tag}" Foreground="{DynamicResource Muted}" Margin="2,0" Visibility="Collapsed" IsHitTestVisible="False"/><ScrollViewer x:Name="PART_ContentHost"/></Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="Text" Value=""><Setter TargetName="p" Property="Visibility" Value="Visible"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>

    <Style x:Key="PickItem" TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="#FFFFFF"/><Setter Property="FontSize" Value="13"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem"><Border x:Name="b" Background="Transparent" CornerRadius="9" Padding="12,7" Margin="4,1"><ContentPresenter/></Border>
        <ControlTemplate.Triggers><Trigger Property="IsHighlighted" Value="True"><Setter TargetName="b" Property="Background" Value="#24FFFFFF"/></Trigger><Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="#803B8DFF"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Pick" TargetType="ComboBox">
      <Setter Property="Foreground" Value="#FFFFFF"/><Setter Property="FontSize" Value="13"/><Setter Property="Height" Value="30"/><Setter Property="Width" Value="190"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="ItemContainerStyle" Value="{StaticResource PickItem}"/><Setter Property="MaxDropDownHeight" Value="280"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox"><Grid>
        <ToggleButton Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
          <ToggleButton.Template><ControlTemplate TargetType="ToggleButton"><Border x:Name="b" Background="#14FFFFFF" BorderBrush="#30FFFFFF" BorderThickness="1" CornerRadius="15"><Path Data="M0,0 L4,4 L8,0" Stroke="#D5E1E8" StrokeThickness="1.4" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,1,13,0"/></Border>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#26FFFFFF"/></Trigger><Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#6DB2FF"/></Trigger></ControlTemplate.Triggers></ControlTemplate></ToggleButton.Template>
        </ToggleButton>
        <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="14,0,28,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
        <Popup x:Name="PART_Popup" IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" VerticalOffset="4" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
          <Border Background="#FA2C3D49" BorderBrush="#60FFFFFF" BorderThickness="1" CornerRadius="13" Padding="0,4" MinWidth="{TemplateBinding ActualWidth}" MaxHeight="{TemplateBinding MaxDropDownHeight}"><ScrollViewer VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer></Border>
        </Popup></Grid></ControlTemplate></Setter.Value></Setter>
    </Style>

    <Style x:Key="Thumb" TargetType="Thumb"><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb"><Border Background="#40FFFFFF" CornerRadius="2" Margin="3,0"/></ControlTemplate></Setter.Value></Setter></Style>
    <Style x:Key="Page0" TargetType="RepeatButton"><Setter Property="Focusable" Value="False"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter></Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="10"/><Setter Property="MinWidth" Value="10"/><Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
        <Track x:Name="PART_Track" IsDirectionReversed="True">
          <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource Page0}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
          <Track.Thumb><Thumb Style="{StaticResource Thumb}"/></Track.Thumb>
          <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource Page0}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
        </Track>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>

  <Grid x:Name="Root">
    <Grid.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0.8,1"><GradientStop Offset="0" Color="#566C79"/><GradientStop Offset="0.45" Color="#344753"/><GradientStop Offset="1" Color="#1B2831"/></LinearGradientBrush></Grid.Background>
    <Grid.ColumnDefinitions><ColumnDefinition Width="216"/><ColumnDefinition/></Grid.ColumnDefinitions>
    <Rectangle Grid.ColumnSpan="2" IsHitTestVisible="False"><Rectangle.Fill><RadialGradientBrush Center="0.62,-0.05" GradientOrigin="0.62,-0.05" RadiusX="0.6" RadiusY="0.6"><GradientStop Offset="0" Color="#5098B4C3"/><GradientStop Offset="1" Color="#0098B4C3"/></RadialGradientBrush></Rectangle.Fill></Rectangle>
    <Ellipse Width="420" Height="330" Margin="-105,-86,0,0" HorizontalAlignment="Left" VerticalAlignment="Top" Grid.ColumnSpan="2" IsHitTestVisible="False"><Ellipse.Fill><RadialGradientBrush><GradientStop Offset="0" Color="#700C141B"/><GradientStop Offset="1" Color="#000C141B"/></RadialGradientBrush></Ellipse.Fill></Ellipse>

    <StackPanel Margin="32,24,0,0">
      <Grid Width="148" Height="108" HorizontalAlignment="Left" Margin="-2,0,0,30" IsHitTestVisible="False">
        <Image x:Name="Logo" RenderOptions.BitmapScalingMode="HighQuality"/>
        <Rectangle x:Name="Glint" Visibility="Collapsed"><Rectangle.Fill><LinearGradientBrush StartPoint="0,0.3" EndPoint="1,0.7"><LinearGradientBrush.RelativeTransform><TranslateTransform x:Name="GlintX" X="-0.7"/></LinearGradientBrush.RelativeTransform><GradientStop Offset="0.36" Color="#00FFFFFF"/><GradientStop Offset="0.5" Color="#D8FFFFFF"/><GradientStop Offset="0.64" Color="#00FFFFFF"/></LinearGradientBrush></Rectangle.Fill></Rectangle>
      </Grid>
      <Grid Width="154" HorizontalAlignment="Left">
       <Grid x:Name="NavGlow" Height="36" VerticalAlignment="Top" IsHitTestVisible="False"><Grid.RenderTransform><TranslateTransform x:Name="NavY"/></Grid.RenderTransform>@glass(18,5,clear,40)</Grid>
       <StackPanel>
        <RadioButton x:Name="NavOverview" Style="{StaticResource Nav}" Content="Overview" Tag="M3,11 L12,3 L21,11 M5,10 V21 H19 V10"/>
        <RadioButton x:Name="NavTweaks" Style="{StaticResource Nav}" Content="Tweaks" Tag="M3,7 H13 M19,7 H21 M3,17 H5 M11,17 H21 M16,4 A3,3 0 1 0 16,10 A3,3 0 1 0 16,4 M8,14 A3,3 0 1 0 8,20 A3,3 0 1 0 8,14"/>
        <RadioButton x:Name="NavNvidia" Visibility="Collapsed" Style="{StaticResource Nav}" Content="NVIDIA" Tag="M7,7 H17 V17 H7 Z M10,3 V7 M14,3 V7 M10,17 V21 M14,17 V21 M3,10 H7 M3,14 H7 M17,10 H21 M17,14 H21"/>
        <RadioButton x:Name="NavApps" Style="{StaticResource Nav}" Content="Install apps" Tag="M12,3 V15 M7,10 L12,15 L17,10 M4,20 H20"/>
        <RadioButton x:Name="NavRemove" Style="{StaticResource Nav}" Content="Remove apps" Tag="M4,6 H20 M9,6 V3 H15 V6 M6,6 L7,21 H17 L18,6"/>
        <RadioButton x:Name="NavStartup" Style="{StaticResource Nav}" Content="Startup" Tag="M12,3 V12 M7,6 A8,8 0 1 0 17,6"/>
        <RadioButton x:Name="NavClean" Style="{StaticResource Nav}" Content="Clean up" Tag="M12,3 L14,10 L21,12 L14,14 L12,21 L10,14 L3,12 L10,10 Z"/>
        <RadioButton x:Name="NavActivity" Style="{StaticResource Nav}" Content="Activity" Tag="M3,12 H8 L10,5 L14,19 L16,12 H21"/>
       </StackPanel>
      </Grid>
    </StackPanel>

    <Grid Grid.Column="1" Margin="36,36,0,0">
      <!-- Overview -->
      <ScrollViewer x:Name="PageOverview" VerticalScrollBarVisibility="Auto" Focusable="False">
        <StackPanel Margin="0,0,48,30">
          <TextBlock Text="Overview" Style="{StaticResource H1}"/>
          <TextBlock x:Name="PcLine" Style="{StaticResource Quiet}" Text="Reading hardware details" Margin="0,5,0,26"/>
          <Border x:Name="UserNotice" Visibility="Collapsed" BorderBrush="{DynamicResource Warn}" BorderThickness="1" CornerRadius="14" Padding="16,11" Margin="0,0,0,22">
            <TextBlock FontSize="13" TextWrapping="Wrap" Text="You signed in to Windows with one account but approved this app with another. Tweaks to the desktop, mouse and privacy will change the approving account, not yours."/>
          </Border>
          <ContentControl Style="{StaticResource Tile}" Height="262" Padding="30,20,30,24">
            <Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition/></Grid.RowDefinitions>
              <StackPanel Orientation="Horizontal">
                <StackPanel Width="100"><TextBlock x:Name="CpuNow" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="32" FontWeight="Light" Text="0%"/>
                  <StackPanel Orientation="Horizontal"><Ellipse Width="7" Height="7" Fill="#5AA8FF" Margin="1,2,7,0"/><TextBlock Text="Processor" Style="{StaticResource Quiet}"/></StackPanel></StackPanel>
                <StackPanel><TextBlock x:Name="MemNow" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="32" FontWeight="Light" Text="0%"/>
                  <StackPanel Orientation="Horizontal"><Ellipse Width="7" Height="7" Fill="#FFFFFF" Margin="1,2,7,0"/><TextBlock Text="Memory" Style="{StaticResource Quiet}"/></StackPanel></StackPanel>
              </StackPanel>
              <Border Grid.Row="1" Margin="0,10,0,0" BorderBrush="#26FFFFFF" BorderThickness="0,0,0,1">
                <Canvas x:Name="Chart" ToolTip="Last 60 seconds" Background="Transparent"><Canvas><Canvas.RenderTransform><TranslateTransform x:Name="ChartX"/></Canvas.RenderTransform>
                  <Path x:Name="CpuArea"><Path.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Offset="0" Color="#663B8DFF"/><GradientStop Offset="1" Color="#003B8DFF"/></LinearGradientBrush></Path.Fill></Path>
                  <Path x:Name="MemLine" Stroke="#B0FFFFFF" StrokeThickness="1.5"/>
                  <Path x:Name="CpuGlow" Stroke="#3B8DFF" StrokeThickness="5" Opacity="0.55"><Path.Effect><BlurEffect Radius="10"/></Path.Effect></Path>
                  <Path x:Name="CpuLine" Stroke="#6DB2FF" StrokeThickness="2"/>
                </Canvas></Canvas>
              </Border>
            </Grid>
          </ContentControl>
          <Grid Margin="0,34,0,0">
            <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="34"/><ColumnDefinition/></Grid.ColumnDefinitions>
            <ContentControl Style="{StaticResource Tile}" Height="86" Padding="26,0,24,0">
              <Grid><StackPanel VerticalAlignment="Center"><TextBlock x:Name="CleanTitle" Text="Measuring clutter" FontSize="16" FontWeight="SemiBold"/><TextBlock Text="Temporary files and old updates" Style="{StaticResource Quiet}" Margin="0,4,0,0"/></StackPanel>
                <Button x:Name="TileClean" Style="{StaticResource Primary}" Content="Clean up" HorizontalAlignment="Right"/></Grid>
            </ContentControl>
            <ContentControl Grid.Column="2" Style="{StaticResource Tile}" Height="86" Padding="26,0,24,0">
              <Grid><StackPanel VerticalAlignment="Center"><TextBlock x:Name="TweakTitle" FontSize="16" FontWeight="SemiBold"/><TextBlock x:Name="TweakSub" Style="{StaticResource Quiet}" Margin="0,4,0,0"/></StackPanel>
                <Button x:Name="TileTweaks" Style="{StaticResource Primary}" Content="Review" HorizontalAlignment="Right"/></Grid>
            </ContentControl>
          </Grid>
          <UniformGrid Rows="1" Margin="0,30,0,0">
            <Button x:Name="JobUpdate" Tag="Invoke-UpgradeJob" Style="{StaticResource Plain}" ToolTip="Updates everything winget can. Installing accepts each app's license terms."><StackPanel Orientation="Horizontal"><Path Style="{StaticResource Icon}" Data="M20,12 A8,8 0 1 1 17,6 M17,1 V6 H12"/><TextBlock Text="Update all apps" Margin="10,0,0,0"/></StackPanel></Button>
            <Button x:Name="JobRepair" Tag="Invoke-RepairJob" Style="{StaticResource Plain}" ToolTip="Runs DISM, then System File Checker. Takes 10 minutes or more."><StackPanel Orientation="Horizontal"><Path Style="{StaticResource Icon}" Data="M14,6 A5,5 0 0 0 20,12 L10,22 L4,16 Z"/><TextBlock Text="Repair Windows" Margin="10,0,0,0"/></StackPanel></Button>
            <Button x:Name="JobRestore" Tag="Invoke-RestorePointJob" Style="{StaticResource Plain}" ToolTip="A way back if something goes wrong."><StackPanel Orientation="Horizontal"><Path Style="{StaticResource Icon}" Data="M4,12 A8,8 0 1 0 7,6 M7,1 V6 H12 M12,8 V12 L15,14"/><TextBlock Text="Restore point" Margin="10,0,0,0"/></StackPanel></Button>
            <Button x:Name="JobDns" Tag="Invoke-DnsJob" Style="{StaticResource Plain}" ToolTip="Helps when one website will not load."><StackPanel Orientation="Horizontal"><Path Style="{StaticResource Icon}" Data="M12,3 A9,9 0 1 0 12,21 A9,9 0 1 0 12,3 M3,12 H21 M12,3 C7,8 7,16 12,21 C17,16 17,8 12,3"/><TextBlock Text="Clear DNS" Margin="10,0,0,0"/></StackPanel></Button>
          </UniformGrid>
        </StackPanel>
      </ScrollViewer>

      <!-- Tweaks -->
      <DockPanel x:Name="PageTweaks" Visibility="Collapsed">
        <StackPanel DockPanel.Dock="Top" Margin="0,0,48,8">
          <TextBlock Text="Tweaks" Style="{StaticResource H1}"/><TextBlock Style="{StaticResource Quiet}" Margin="0,5,0,18" Text="Switches show how this PC is set now. Flip what you want, then apply."/>
          <DockPanel LastChildFill="False">
            <RadioButton x:Name="TabSpeed" Style="{StaticResource Tab}" Content="Speed" Tag="Speed"/><RadioButton x:Name="TabGraphics" Style="{StaticResource Tab}" Content="Graphics" Tag="Graphics"/><RadioButton x:Name="TabPrivacy" Style="{StaticResource Tab}" Content="Privacy" Tag="Privacy"/>
            <RadioButton x:Name="TabDesktop" Style="{StaticResource Tab}" Content="Desktop" Tag="Desktop"/><RadioButton x:Name="TabDisk" Style="{StaticResource Tab}" Content="Disk" Tag="Disk"/>
            <TextBox x:Name="TweakSearch" DockPanel.Dock="Right" Style="{StaticResource Input}" Tag="Search" Width="150"/><Button x:Name="RecBtn" DockPanel.Dock="Right" Style="{StaticResource Link}" Content="Select recommended" Margin="0,0,8,0"/>
          </DockPanel>
        </StackPanel>
        <ScrollViewer x:Name="TweakScroll" VerticalScrollBarVisibility="Auto" Focusable="False"><StackPanel x:Name="TweakList" Margin="0,0,38,84"/></ScrollViewer>
      </DockPanel>

      <!-- NVIDIA -->
      <ScrollViewer x:Name="PageNvidia" Visibility="Collapsed" VerticalScrollBarVisibility="Auto" Focusable="False">
        <StackPanel Margin="0,0,48,90">
          <TextBlock Text="NVIDIA" Style="{StaticResource H1}"/>
          <TextBlock Style="{StaticResource Quiet}" Margin="0,5,0,26" Text="Set everything in one click, or choose each option yourself. Games with their own profile in NVIDIA Control Panel keep it."/>
          <ContentControl Style="{StaticResource Tile}" Height="104" Padding="30,0,28,0">
            <Grid><StackPanel VerticalAlignment="Center" HorizontalAlignment="Left" MaxWidth="470"><TextBlock x:Name="NvTitle" FontSize="18" FontWeight="SemiBold"/><TextBlock x:Name="NvSub" Style="{StaticResource Quiet}" Margin="0,5,0,0"/></StackPanel>
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Right"><Button x:Name="NvBack" Style="{StaticResource Plain}" Content="Put my settings back" ToolTip="Restores the settings you had before"/><Button x:Name="NvGo" Style="{StaticResource Primary}" Height="38" Padding="26,0" Content="Maximize FPS" Margin="6,0,0,0"/></StackPanel></Grid>
          </ContentControl>
          <TextBlock Text="Monitors" Style="{StaticResource H2}" Margin="0,30,0,6"/>
          <UniformGrid x:Name="MonList" Columns="2" Margin="0,0,-34,0"/>
          <StackPanel Orientation="Horizontal" Margin="0,28,0,6"><TextBlock Text="Your settings" Style="{StaticResource H2}" Margin="0"/><Ellipse Width="6" Height="6" Fill="{DynamicResource Accent}" Margin="18,2,7,0"/><TextBlock Text="A faster choice is available" Style="{StaticResource Quiet}" VerticalAlignment="Center"/></StackPanel>
          <UniformGrid x:Name="NvList" Columns="2" Margin="0,0,-34,0"/>
          <TextBlock Style="{StaticResource Quiet}" Margin="0,24,40,0" Text="Games may look slightly rougher, and the picture can tear with VSync off. G-Sync, DSR and image scaling are left as you have them."/>
          <TextBlock Style="{StaticResource Quiet}" Margin="0,10,40,0" Text="NVIDIA Reflex is built into each game, so no program can switch it on for you. Look for it in the game's graphics settings and choose On + Boost."/>
        </StackPanel>
      </ScrollViewer>

      <!-- Install apps -->
      <DockPanel x:Name="PageApps" Visibility="Collapsed">
        <StackPanel DockPanel.Dock="Top" Margin="0,0,48,20">
          <TextBlock Text="Install apps" Style="{StaticResource H1}"/>
          <Grid Margin="0,5,0,0"><TextBlock Style="{StaticResource Quiet}" Margin="0,0,170,0" VerticalAlignment="Center" Text="Downloaded by Microsoft's winget. Installing accepts each app's license terms."/><TextBox x:Name="AppSearch" Style="{StaticResource Input}" Tag="Search" Width="150" HorizontalAlignment="Right"/></Grid>
        </StackPanel>
        <ScrollViewer VerticalScrollBarVisibility="Auto" Focusable="False"><StackPanel x:Name="AppList" Margin="0,4,38,84"/></ScrollViewer>
      </DockPanel>

      <DockPanel x:Name="PageRemove" Visibility="Collapsed">
        <StackPanel DockPanel.Dock="Top" Margin="0,0,48,20"><TextBlock Text="Remove apps" Style="{StaticResource H1}"/><TextBlock Style="{StaticResource Quiet}" Margin="0,5,0,0" Text="Preinstalled apps on your account. You can get any of them back from the Microsoft Store."/></StackPanel>
        <ScrollViewer VerticalScrollBarVisibility="Auto" Focusable="False"><StackPanel x:Name="RemoveList" Margin="0,0,38,84"/></ScrollViewer>
      </DockPanel>

      <DockPanel x:Name="PageStartup" Visibility="Collapsed">
        <StackPanel DockPanel.Dock="Top" Margin="0,0,48,20"><TextBlock Text="Startup" Style="{StaticResource H1}"/><TextBlock Style="{StaticResource Quiet}" Margin="0,5,0,0" Text="Apps that open when you sign in. Switches save straight away and match Task Manager."/></StackPanel>
        <ScrollViewer VerticalScrollBarVisibility="Auto" Focusable="False"><StackPanel x:Name="StartupList" Margin="0,0,38,84"/></ScrollViewer>
      </DockPanel>

      <DockPanel x:Name="PageClean" Visibility="Collapsed">
        <StackPanel DockPanel.Dock="Top" Margin="0,0,48,20"><TextBlock Text="Clean up" Style="{StaticResource H1}"/><TextBlock Style="{StaticResource Quiet}" Margin="0,5,0,0" Text="Your documents, downloads and browser data are never touched."/></StackPanel>
        <ScrollViewer VerticalScrollBarVisibility="Auto" Focusable="False"><StackPanel x:Name="CleanList" Margin="0,0,38,84"/></ScrollViewer>
      </DockPanel>

      <DockPanel x:Name="PageActivity" Visibility="Collapsed">
        <Grid DockPanel.Dock="Top" Margin="0,0,48,20">
          <StackPanel><TextBlock Text="Activity" Style="{StaticResource H1}"/><TextBlock Style="{StaticResource Quiet}" Margin="0,5,0,0" Text="Everything done to this PC since you opened the app."/></StackPanel>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Bottom"><Button x:Name="UndoAllBtn" Style="{StaticResource Link}" Content="Undo all tweaks" ToolTip="Puts back every setting this app has changed"/><Button x:Name="RestoreBtn" Style="{StaticResource Link}" Content="System Restore" ToolTip="Opens Windows System Restore, where you pick one"/><Button x:Name="LogBtn" Style="{StaticResource Link}" Content="Open full log"/></StackPanel>
        </Grid>
        <ContentControl Style="{StaticResource Tile}" Margin="0,0,48,36" Padding="24,18,12,18">
          <TextBox x:Name="LogBox" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Background="Transparent" Foreground="{DynamicResource Text}" BorderThickness="0" FontSize="12.5"/>
        </ContentControl>
      </DockPanel>
    </Grid>

    <!-- Floating bar: the one place where things get applied -->
    <Grid x:Name="Bar" Grid.Column="1" HorizontalAlignment="Center" VerticalAlignment="Bottom" Margin="24,0,36,24" MinHeight="54" Visibility="Collapsed">
      @glass(27,6,solid,100)
      <StackPanel Orientation="Horizontal" Margin="26,10,14,10" VerticalAlignment="Center">
        <Path x:Name="BarDone" Data="M1,6 L5.5,10.5 L14,1.5" Stroke="{DynamicResource Accent}" StrokeThickness="2" StrokeDashArray="10,10" StrokeLineJoin="Round" VerticalAlignment="Center" Margin="0,0,12,0" Visibility="Collapsed"/>
        <StackPanel VerticalAlignment="Center" Margin="0,0,22,0">
          <TextBlock x:Name="BarText" FontSize="14" FontWeight="SemiBold" TextWrapping="Wrap" MaxWidth="470"/>
          <Grid x:Name="BarTrack" Height="3" Margin="0,7,0,1" HorizontalAlignment="Left" Width="260" Visibility="Collapsed">
            <Rectangle RadiusX="1.5" RadiusY="1.5" Fill="#30FFFFFF"/><Rectangle x:Name="BarFill" RadiusX="1.5" RadiusY="1.5" Fill="{DynamicResource Accent}" HorizontalAlignment="Left" Width="0"/>
          </Grid>
        </StackPanel>
        <TextBlock x:Name="RestoreNote" Style="{StaticResource Quiet}" VerticalAlignment="Center" Text="A restore point is made first" Margin="0,0,10,0"/>
        <Button x:Name="BarUndo" Style="{StaticResource Link}" Content="Undo" ToolTip="Puts back what that just changed"/>
        <Button x:Name="BarNo" Style="{StaticResource Plain}"/>
        <Button x:Name="BarYes" Style="{StaticResource Primary}" Margin="6,0,0,0"/>
      </StackPanel>
    </Grid>

    <!-- Review: everything about to change, before anything does -->
    <Grid x:Name="Review" Grid.ColumnSpan="2" Background="#B0101820" Visibility="Collapsed" KeyboardNavigation.TabNavigation="Cycle" KeyboardNavigation.DirectionalNavigation="Cycle">
      <Grid Width="540" MaxHeight="560" Margin="0,50" HorizontalAlignment="Center" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5"><Grid.RenderTransform><ScaleTransform x:Name="ReviewScale"/></Grid.RenderTransform>@glass(28,7,solid,100)
        <DockPanel Margin="32,26,24,24">
          <TextBlock x:Name="ReviewTitle" DockPanel.Dock="Top" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="20" FontWeight="SemiBold"/>
          <TextBlock x:Name="ReviewSub" DockPanel.Dock="Top" Style="{StaticResource Quiet}" Margin="0,5,8,14"/>
          <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,8,0"><Button x:Name="ReviewNo" Style="{StaticResource Plain}" Content="Go back"/><Button x:Name="ReviewYes" Style="{StaticResource Primary}" Height="36" Content="I understand, apply" Margin="8,0,0,0"/></StackPanel>
          <ScrollViewer x:Name="ReviewScroll" VerticalScrollBarVisibility="Auto" Focusable="False"><StackPanel x:Name="ReviewList" Margin="0,0,8,0"/></ScrollViewer>
        </DockPanel>
      </Grid>
    </Grid>

    <StackPanel Grid.Column="1" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,18,34,0">
      <Button x:Name="MinBtn" Style="{StaticResource Caption}" Tag="M0,5 H10" ToolTip="Minimize"/>
      <Button x:Name="MaxBtn" Style="{StaticResource Caption}" Tag="M0.5,0.5 H9.5 V9.5 H0.5 Z" ToolTip="Maximize"/>
      <Button x:Name="CloseBtn" Style="{StaticResource Caption}" Tag="M0,0 L10,10 M10,0 L0,10" ToolTip="Close"/>
    </StackPanel>
  </Grid>
</Window>
'@
$Layout = [regex]::Replace($Layout, '@glass\((\d+),(\d+),(\w+),(\d+)\)', { param($m) Get-Glass $m.Groups[1].Value $m.Groups[2].Value $m.Groups[3].Value $m.Groups[4].Value })
$Layout = [regex]::Replace($Layout, '@when\((\w+); ([^)]+)\)', { param($m) Get-When $m.Groups[1].Value $m.Groups[2].Value })
[xml]$Xaml = $Layout
# endregion

# region 4. Behaviour -------------------------------------------------------
$Window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $Xaml))
# The launcher hands these over as bytes; running the script directly reads them from the assets folder.
if (-not $LogoBytes -and $Self) { $LogoBytes = [IO.File]::ReadAllBytes((Join-Path (Split-Path $Self) 'assets\logo.png')) }
if (-not $IconBytes -and $Self) { $IconBytes = [IO.File]::ReadAllBytes((Join-Path (Split-Path $Self) 'assets\icon.png')) }
function ConvertTo-Image([byte[]]$Bytes) {
    $image = New-Object Windows.Media.Imaging.BitmapImage
    $image.BeginInit(); $image.CacheOption = 'OnLoad'; $image.StreamSource = New-Object IO.MemoryStream (, $Bytes); $image.EndInit(); $image.Freeze()
    $image
}
$UI = @{}
$Xaml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object {
    $n = $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
    if ($n) { $c = $Window.FindName($n); if ($c) { $UI[$n] = $c } }
}
$Window.Title = $AppName
if ($LogoBytes) { $UI.Logo.Source = ConvertTo-Image $LogoBytes }
if ($IconBytes) { $Window.Icon = ConvertTo-Image $IconBytes }

$Build   = [int](Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuildNumber').Value
$NvNow   = @{}      # NVIDIA setting id -> value right now
$HasNvidia = [GlintGraphics]::HasNvidia()
$State   = @{ Page = 'Overview'; Review = $null; LastRead = [DateTime]::MinValue; Notice = $null; TrialEnd = $null; Trial = @(); TrialOthers = @(); Retry = $null; Confirm = $false; Loaded = @{}; Tab = 'Speed'; Loading = $false; Fill = 0; Done = $null }
$Monitors  = [ordered]@{}   # NVIDIA page row name -> display
$NvCurrent = @{}   # NVIDIA row name -> option in use
$Boxes   = @{ Nvidia = [ordered]@{}; Tweaks = [ordered]@{}; Apps = [ordered]@{}; Remove = [ordered]@{}; Clean = [ordered]@{} }
$Current = @{}      # tweak id -> is it on right now
$Sizes   = @{}      # clean-up id -> bytes
$Jobs    = [Collections.ArrayList]::new()
$History = @{ Cpu = [Collections.Generic.List[double]]::new(); Mem = [Collections.Generic.List[double]]::new() }

# --- motion
# Eases a number from one value to another. The real value is set at once, so nothing ever depends on the animation finishing.
function Move-Smooth($Target, $Property, [double]$From, [double]$To, [int]$Ms, [int]$Wait, [int]$Fps, [scriptblock]$Then) {
    $Target.SetValue($Property, $To)
    if (-not $Motion) { $Target.BeginAnimation($Property, $null); if ($Then) { & $Then }; return }
    $a = New-Object Windows.Media.Animation.DoubleAnimation
    $a.From = $From; $a.To = $To; $a.FillBehavior = 'Stop'
    $a.Duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds($Ms)); $a.BeginTime = [TimeSpan]::FromMilliseconds($Wait)
    $a.EasingFunction = New-Object Windows.Media.Animation.CubicEase
    if ($Fps) { [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($a, $Fps) }
    if ($Then) { $a.Add_Completed($Then) }
    $Target.BeginAnimation($Property, $a)
}
$Slide = @{ Opacity = [Windows.UIElement]::OpacityProperty; X = [Windows.Media.TranslateTransform]::XProperty; Y = [Windows.Media.TranslateTransform]::YProperty }
function Enter-Smooth($Target, [double]$Rise, [int]$Ms) {
    if ($Target.RenderTransform -isnot [Windows.Media.TranslateTransform] -or $Target.RenderTransform.IsFrozen) { $Target.RenderTransform = New-Object Windows.Media.TranslateTransform }
    Move-Smooth $Target $Slide.Opacity 0 1 $Ms
    Move-Smooth $Target.RenderTransform $Slide.Y $Rise 0 $Ms
}
# The bar and the review pop-up fade out before they are taken away. They stop taking clicks straight away.
$Leaving = @{}
$Gone = @{
    Bar    = { if ($Leaving.Bar)    { $Leaving.Remove('Bar');    $UI.Bar.Visibility = 'Collapsed' } }
    Review = { if ($Leaving.Review) { $Leaving.Remove('Review'); $UI.Review.Visibility = 'Collapsed' } }
}
function Hide-Smooth([string]$Name) {
    if ($UI[$Name].Visibility -ne 'Visible' -or $Leaving[$Name]) { return }
    $Leaving[$Name] = $true; $UI[$Name].IsHitTestVisible = $false
    Move-Smooth $UI[$Name] $Slide.Opacity $UI[$Name].Opacity 0 130 0 0 $Gone[$Name]
}
function Show-Smooth([string]$Name, [double]$Rise) {
    if ($UI[$Name].Visibility -eq 'Visible' -and -not $Leaving[$Name]) { return }
    $Leaving.Remove($Name); $UI[$Name].Visibility = 'Visible'; $UI[$Name].IsHitTestVisible = $true
    Enter-Smooth $UI[$Name] $Rise 200
}
function Set-Progress([double]$Width) {
    if ($Width -eq $State.Fill) { return }
    $from = if ($Width -lt $State.Fill) { $Width } else { $UI.BarFill.Width }
    $State.Fill = $Width
    Move-Smooth $UI.BarFill ([Windows.FrameworkElement]::WidthProperty) $from $Width 350
}
# The tick is only for a job that ran to the end without a problem.
function Update-DoneMark {
    $done = $State.Notice -and [object]::ReferenceEquals($State.Notice, $State.Done) -and -not $Sync.Busy -and -not $State.TrialEnd
    if (-not $done) { $UI.BarDone.Visibility = 'Collapsed' }
    elseif ($UI.BarDone.Visibility -ne 'Visible') { $UI.BarDone.Visibility = 'Visible'; Move-Smooth $UI.BarDone ([Windows.Shapes.Shape]::StrokeDashOffsetProperty) 10 0 420 }
}
function Start-LogoGlint {
    if (-not $Motion -or -not $UI.Logo.Source) { $UI.Logo.Opacity = 1; return }
    Move-Smooth $UI.Logo $Slide.Opacity 0 1 700
    $mask = New-Object Windows.Media.ImageBrush $UI.Logo.Source; $mask.Stretch = 'Uniform'
    $UI.Glint.OpacityMask = $mask; $UI.Glint.Visibility = 'Visible'
    Move-Smooth $UI.GlintX $Slide.X -0.7 0.7 1900 450 0 { $UI.Glint.Visibility = 'Collapsed' }
}

# --- small builders
function New-Text([string]$Text, [string]$Style, [string]$Color) {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Text
    if ($Style) { $t.SetResourceReference([Windows.FrameworkElement]::StyleProperty, $Style) }
    if ($Color) { $t.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, $Color) }
    $t
}
function New-Group([string]$Title) {
    $outer = New-Object Windows.Controls.StackPanel
    $outer.Margin = '0,0,0,26'; $outer.Tag = $Title
    if ($Title) { [void]$outer.Children.Add((New-Text $Title 'H2')) }
    $outer
}
# One line in a list: title, explanation, small note, control on the right.
function New-Row([string]$Title, [string]$Desc, [string]$Note, [string]$NoteColor, $Control) {
    $line = New-Object Windows.Controls.Border
    $line.BorderThickness = '0,0,0,1'; $line.Padding = '0,12,4,13'
    $line.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty, 'Line')
    $grid = New-Object Windows.Controls.Grid
    foreach ($w in '*', 'Auto', 'Auto') {
        $col = New-Object Windows.Controls.ColumnDefinition
        $col.Width = [Windows.GridLengthConverter]::new().ConvertFromInvariantString($w)
        $grid.ColumnDefinitions.Add($col)
    }
    $words = New-Object Windows.Controls.StackPanel
    $words.VerticalAlignment = 'Center'
    [void]$words.Children.Add((New-Text $Title))
    if ($Desc) { $d = New-Text $Desc 'Quiet'; $d.Margin = '0,3,0,0'; $d.MaxWidth = 540; $d.HorizontalAlignment = 'Left'; [void]$words.Children.Add($d) }
    [void]$grid.Children.Add($words)
    $n = New-Text $Note 'Quiet' $NoteColor
    $n.VerticalAlignment = 'Center'; $n.Margin = '20,0,26,0'
    [Windows.Controls.Grid]::SetColumn($n, 1); [void]$grid.Children.Add($n)
    if ($Control) {
        [Windows.Automation.AutomationProperties]::SetName($Control, $Title)
        [Windows.Controls.Grid]::SetColumn($Control, 2); [void]$grid.Children.Add($Control)
    }
    $line.Child = $grid
    $line.Tag = @{ Search = "$Title $Desc".ToLower(); Note = $n }
    $line
}
function New-Check([string]$Style, $Tag) {
    $c = New-Object Windows.Controls.CheckBox
    $c.SetResourceReference([Windows.FrameworkElement]::StyleProperty, $Style)
    $c.Tag = $Tag
    $c
}
function Get-Plural([int]$N, [string]$Word) { if ($N -eq 1) { "1 $Word" } else { "$N ${Word}s" } }

# --- background work
$Functions = 'Write-Log', 'Set-Step', 'Format-Size', 'Open-Hive', 'Get-Reg', 'Set-Reg', 'Remove-Reg', 'Get-FirstMissingKey', 'Remove-EmptyKeys',
    'Read-Backup', 'Save-Backup', 'Invoke-Tool', 'Get-NvState', 'Set-Nvidia', 'Update-Live', 'Get-LastPoint', 'Invoke-KeepRates', 'Set-Monitors', 'Get-Original', 'Merge-Original', 'Enable-Tweak', 'Disable-Tweak', 'New-SafetyPoint', 'Test-RegOn', 'Set-Tweak', 'Invoke-UndoAllJob', 'Invoke-TweakJob', 'Invoke-Winget',
    'Invoke-InstallJob', 'Get-InstalledIds', 'Invoke-UpgradeJob', 'Get-RemovableApps', 'Invoke-RemoveJob', 'Get-CleanSizes', 'Test-UpdatePending', 'Invoke-CleanJob',
    'Invoke-RepairJob', 'Invoke-DnsJob', 'Invoke-RestorePointJob', 'Get-PcInfo'
$Session = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
foreach ($f in $Functions) {
    $Session.Commands.Add((New-Object Management.Automation.Runspaces.SessionStateFunctionEntry $f, (Get-Item "function:$f").Definition))
}
foreach ($v in 'Sync', 'Tweaks', 'CleanTargets', 'BackupFile', 'AppName', 'NvidiaIds', 'HighPlan', 'UltimateBase', 'UltimatePlan', 'BalancedPlan', 'PowerKey') {
    $Session.Variables.Add((New-Object Management.Automation.Runspaces.SessionStateVariableEntry $v, (Get-Variable $v -ValueOnly), ''))
}
# Main jobs run one at a time and own the action bar. Quiet ones only read and can overlap.
function Start-Work([string]$Command, [hashtable]$Arguments, [scriptblock]$Then, [switch]$Quiet) {
    if (-not $Quiet) {
        if ($Sync.Busy) { return }
        $Sync.Busy = $true; $Sync.Cancel = $false; $State.Notice = $null; $State.Confirm = $false
        Set-Step 'Working' 0 0
    }
    $rs = [Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($Session)
    $rs.ApartmentState = 'STA'; $rs.Open()
    $ps = [PowerShell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddCommand($Command)
    if ($Arguments) { [void]$ps.AddParameters($Arguments) }
    [void]$Jobs.Add(@{ PS = $ps; Handle = $ps.BeginInvoke(); Then = $Then; Quiet = [bool]$Quiet })
    Update-Bar
}
function Complete-Work {
    foreach ($j in @($Jobs | Where-Object { $_.Handle.IsCompleted })) {
        $Jobs.Remove($j)
        $result = @()
        try { $result = @($j.PS.EndInvoke($j.Handle)) }
        catch {
            $why = $_.Exception; while ($why.InnerException) { $why = $why.InnerException }
            Write-Log "Failed: $($why.Message)"
            if (-not $j.Quiet) { $result = @([pscustomobject]@{ Message = $why.Message; After = @(); Failed = 1 }) }
        }
        $j.PS.Runspace.Dispose(); $j.PS.Dispose()
        if (-not $j.Quiet) { $Sync.Busy = $false; $State.Notice = $result | Select-Object -Last 1; $State.Done = if ($State.Notice -and -not $State.Notice.Failed -and -not $Sync.Cancel) { $State.Notice } }
        if ($j.Then) { & $j.Then $result }
        Update-Bar
    }
}

# --- action bar
function Get-Picked([string]$Page) {
    if ($Page -eq 'Nvidia') { return @(foreach ($n in $Boxes.Nvidia.Keys) { if ("$($Boxes.Nvidia[$n].SelectedItem)" -ne $NvCurrent[$n]) { $n } }) }
    @(foreach ($id in $Boxes[$Page].Keys) {
        $on = [bool]$Boxes[$Page][$id].IsChecked
        if ($Page -eq 'Tweaks') { if ($on -ne $Current[$id]) { $id } } elseif ($on) { $id }
    })
}
function Show-Bar([string]$Text, [string]$No, [string]$Yes, [bool]$Restore, [bool]$Track) {
    Show-Smooth 'Bar' 18; Update-DoneMark; $UI.BarText.Text = $Text
    $UI.BarNo.Content = $No; $UI.BarYes.Content = $Yes
    $UI.BarNo.Visibility       = if ($No)      { 'Visible' } else { 'Collapsed' }
    $UI.BarYes.Visibility      = if ($Yes)     { 'Visible' } else { 'Collapsed' }
    $UI.BarUndo.Visibility = 'Collapsed'; $UI.BarUndo.Content = 'Undo'
    $UI.RestoreNote.Visibility = if ($Restore) { 'Visible' } else { 'Collapsed' }
    $UI.BarTrack.Visibility    = if ($Track)   { 'Visible' } else { 'Collapsed' }
}
function Update-Bar {
    if ($Sync.Busy) {
        $text = $Sync.Status
        if ($Sync.Steps) { $text += " ($($Sync.Step) of $($Sync.Steps))"; Set-Progress (260 * [Math]::Max(0, $Sync.Step - 1) / $Sync.Steps) }
        $no = 'Stop after this step'; if ($Sync.Cancel) { $no = 'Stopping' }
        if (-not $Sync.Steps) { $no = '' }
        Show-Bar $text $no '' $false ([bool]$Sync.Steps)
        return
    }
    if ($State.TrialEnd) {
        $left = [Math]::Max(0, [Math]::Ceiling(($State.TrialEnd - (Get-Date)).TotalSeconds))
        Show-Bar "Look at every screen. No flashing or black screens? Going back in $left" 'Go back' 'All steady' $false $false
        if ($State.TrialOthers.Count) { $UI.BarUndo.Content = 'Keep main only'; $UI.BarUndo.Visibility = 'Visible' }
        return
    }
    if ($State.Notice) {
        $yes = ''; $extra = ''
        $after = @($State.Notice.After)
        if ($after -contains 'Restart') { $extra = ' Restart the PC to finish.' }
        elseif ($after -contains 'Sign out') { $extra = ' Sign out and back in to finish.' }
        elseif ($after -contains 'Explorer') { $extra = ' Restart Explorer to finish.'; $yes = 'Restart Explorer' }
        elseif ($State.Notice.NoPoint) { $yes = 'Apply without one' }
        elseif ($State.Notice.Failed) { $yes = 'Open Activity' }
        elseif ($after -contains 'Games') { $extra = ' Reopen any running games.' }
        Show-Bar ($State.Notice.Message + $extra) 'Dismiss' $yes $false $false
        if (@($State.Notice.Undo).Count -and $State.Notice.Undo) { $UI.BarUndo.Visibility = 'Visible' }
        return
    }
    if ($State.Page -notin 'Tweaks', 'Nvidia', 'Apps', 'Remove', 'Clean') { Hide-Smooth 'Bar'; return }
    $n = @(Get-Picked $State.Page).Count
    if (-not $n) { Hide-Smooth 'Bar'; return }
    switch ($State.Page) {
        'Tweaks' { Show-Bar "$(Get-Plural $n 'change') ready" 'Discard' 'Apply changes' $true $false }
        'Nvidia' { Show-Bar "$(Get-Plural $n 'change') ready" 'Discard' 'Apply changes' $true $false }
        'Apps'   { Show-Bar "$(Get-Plural $n 'app') selected" 'Clear' 'Install' $false $false }
        'Remove' {
            if ($State.Confirm) { Show-Bar "Remove $(Get-Plural $n 'app') and their data from your account?" 'Keep them' 'Yes, remove' $false $false }
            else { Show-Bar "$(Get-Plural $n 'app') selected" 'Clear' 'Remove' $false $false }
        }
        'Clean'  {
            $sum = 0; foreach ($id in (Get-Picked 'Clean')) { if ($Sizes[$id] -gt 0) { $sum += $Sizes[$id] } }
            $text = "$(Get-Plural $n 'item') selected"; if ($sum) { $text = "Up to $(Format-Size $sum) to free" }
            if ($State.Confirm) { Show-Bar 'Empty the Recycle Bin for good? Those files cannot be recovered.' 'Go back' 'Yes, clean up' $false $false }
            else { Show-Bar $text 'Clear' 'Clean up' $false $false }
        }
    }
}
function Select-Changed { if (-not $State.Loading) { $State.Notice = $null; $State.Confirm = $false; Update-Bar } }
function Clear-Picks {
    $State.Loading = $true
    if ($State.Page -eq 'Nvidia') { foreach ($n in $Boxes.Nvidia.Keys) { $Boxes.Nvidia[$n].SelectedItem = $NvCurrent[$n] } }
    else { foreach ($id in $Boxes[$State.Page].Keys) { $Boxes[$State.Page][$id].IsChecked = ($State.Page -eq 'Tweaks' -and $Current[$id]) } }
    $State.Loading = $false
    Select-Changed
}

# --- pages
function Sync-Tweaks {
    $State.LastRead = Get-Date
    $State.Loading = $true
    $NvNow.Clear()
    if ($HasNvidia) {
        try {
            foreach ($id in $NvidiaIds) { $NvNow[$id] = [uint32]0; if ($NvidiaDefaults.ContainsKey($id)) { $NvNow[$id] = [uint32]$NvidiaDefaults[$id] } }
            foreach ($v in [GlintGraphics]::NvRead($NvidiaIds)) { if ($v.Found) { $NvNow[$v.Id] = $v.Value } }
        }
        catch { Write-Log "Could not read the NVIDIA settings. $($_.Exception.Message)" }
    }
    foreach ($t in $Tweaks) { if ($Boxes.Tweaks.Contains($t.Id)) { $Current[$t.Id] = $(try { [bool](Test-Tweak $t) } catch { Write-Log "Could not check $($t.Name): $($_.Exception.Message)"; $false }); $Boxes.Tweaks[$t.Id].IsChecked = $Current[$t.Id] } }
    $State.Loading = $false
    if ($HasNvidia) { Update-NvidiaPage }
}
function Initialize-Tweaks {
    $groups = [ordered]@{}
    foreach ($t in $Tweaks) {
        if ($t.Min -and $Build -lt $t.Min) { continue }
        if ($t.Page) { continue }      # has a page of its own
        if ($t.Special -eq 'MaxRefresh' -and ($HasNvidia -or -not @([GlintGraphics]::Displays()).Count)) { continue }   # NVIDIA PCs have it on the NVIDIA page
        if (-not $groups.Contains($t.Group)) { $groups[$t.Group] = New-Group $t.Group; [void]$UI.TweakList.Children.Add($groups[$t.Group]) }
        $box = New-Check 'Switch' $t.Id
        $box.Add_Checked({ Select-Changed }); $box.Add_Unchecked({ Select-Changed })
        if ($t.Id -in 'PowerPlan', 'UltimatePlan') {
            $box.Add_Checked({
                $other = 'PowerPlan'; if ($this.Tag -eq 'PowerPlan') { $other = 'UltimatePlan' }
                if ($Boxes.Tweaks.Contains($other) -and -not $State.Loading) { $Boxes.Tweaks[$other].IsChecked = $false }
            })
        }
        $note = switch ($t.After) { 'Restart' { 'After restart' } 'Sign out' { 'After sign-out' } default { '' } }
        $color = 'Muted'
        if ($t.Caution) { $color = 'Warn'; $note = if ($note) { "Read first, $($note.ToLower())" } else { 'Read first' } }
        [void]$groups[$t.Group].Children.Add((New-Row $t.Name $t.Desc $note $color $box))
        $Boxes.Tweaks[$t.Id] = $box
    }
    Sync-Tweaks
}
function Get-NvPairs([string]$Name, [string]$Option) {
    $n = $NvidiaSettings | Where-Object { $_.Name -eq $Name }
    for ($i = 0; $i -lt $n.Ids.Count; $i++) { $v = $n.Options[$Option][$i]; if ($null -ne $v) { , @([uint32]$n.Ids[$i], [uint32]$v) } }
}
function Get-NvOption($Setting) {
    foreach ($o in $Setting.Options.Keys) {
        $hit = $true
        for ($i = 0; $i -lt $Setting.Ids.Count; $i++) { $v = $Setting.Options[$o][$i]; if ($null -ne $v -and $NvNow[[uint32]$Setting.Ids[$i]] -ne [uint32]$v) { $hit = $false } }
        if ($hit) { return $o }
    }
    'Custom'
}
# Rows for the monitors that are plugged in right now, each listing only the rates that monitor offers.
function Update-Monitors {
    $found = @([GlintGraphics]::Displays()); $n = 1
    foreach ($k in $Monitors.Keys) { $Boxes.Nvidia.Remove($k); $NvCurrent.Remove($k) }
    $Monitors.Clear(); $UI.MonList.Children.Clear()
    foreach ($d in ($found | Sort-Object { -not $_.Main })) {
        $label = 'Main monitor'; if (-not $d.Main) { $n++; $label = "Monitor $n" }
        $Monitors[$label] = $d
        $pick = New-PickRow $UI.MonList $label "$($d.Width) x $($d.Height)" "Fastest: $($d.Max) Hz" @($d.Rates | ForEach-Object { "$_ Hz" })
        $NvCurrent[$label] = "$($d.Now) Hz"; $pick.SelectedItem = "$($d.Now) Hz"
        $UI.MonList.Children[$UI.MonList.Children.Count - 1].Tag.Visibility = if ($d.Now -lt $d.Max) { 'Visible' } else { 'Hidden' }
    }
}
# Monitors that could go faster. One the person has said is not steady at top speed is left out of the one-click button.
function Get-SlowMonitors { @($Monitors.Keys | Where-Object { $Monitors[$_].Now -lt $Monitors[$_].Max -and (Get-Skipped) -notcontains "$($Monitors[$_].Device) $($Monitors[$_].Max)" }) }
$SkipFile = Join-Path $DataDir 'unsteady-monitors.txt'
function Get-Skipped { if (Test-Path -LiteralPath $SkipFile) { @([IO.File]::ReadAllLines($SkipFile)) } }
function New-RateChange($Rates) {
    $c = @{ Id = 'MaxRefresh'; On = $true; Rates = @{}; Rows = [ordered]@{} }
    foreach ($k in $Rates.Keys) { $c.Rates[$Monitors[$k].Device] = $Rates[$k]; $c.Rows[$k] = "$($Monitors[$k].Now) Hz to $($Rates[$k]) Hz" }
    $c
}
function New-NvChange([hashtable]$Picks, [bool]$Best) {
    @{ Id = 'NvidiaMax'; On = $true; Best = $Best; Nv = @(foreach ($n in $Picks.Keys) { Get-NvPairs $n $Picks[$n] }); Lines = @(foreach ($n in $Picks.Keys) { "$n, $($NvCurrent[$n]) to $($Picks[$n])" }); Picks = $Picks }
}
function New-PickRow($List, [string]$Name, [string]$Detail, [string]$Tip, $Options) {
    $line = New-Object Windows.Controls.Border
    $line.BorderThickness = '0,0,0,1'; $line.Padding = '0,6,0,6'; $line.Margin = '0,0,34,0'
    $line.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty, 'Line')
    $dock = New-Object Windows.Controls.DockPanel
    $pick = New-Object Windows.Controls.ComboBox
    $pick.SetResourceReference([Windows.FrameworkElement]::StyleProperty, 'Pick')
    [Windows.Automation.AutomationProperties]::SetName($pick, $Name)
    [Windows.Controls.DockPanel]::SetDock($pick, 'Right')
    foreach ($o in $Options) { [void]$pick.Items.Add($o) }
    $pick.Add_SelectionChanged({ Select-Changed })
    # the wheel scrolls the page; it must not change a setting by accident
    $pick.Add_PreviewMouseWheel({ if (-not $this.IsDropDownOpen) { $_.Handled = $true; $UI.PageNvidia.ScrollToVerticalOffset($UI.PageNvidia.VerticalOffset - $_.Delta / 2) } })
    $dot = New-Object Windows.Shapes.Ellipse
    $dot.Width = 6; $dot.Height = 6; $dot.Margin = '0,1,12,0'; $dot.VerticalAlignment = 'Center'; $dot.ToolTip = $Tip
    $dot.SetResourceReference([Windows.Shapes.Shape]::FillProperty, 'Accent'); [Windows.Controls.DockPanel]::SetDock($dot, 'Right')
    $label = New-Object Windows.Controls.StackPanel; $label.VerticalAlignment = 'Center'
    [void]$label.Children.Add((New-Text $Name 'Quiet'))
    if ($Detail) { $d = New-Text $Detail 'Quiet'; $d.FontSize = 11.5; $d.Opacity = 0.75; [void]$label.Children.Add($d) }
    [void]$dock.Children.Add($pick); [void]$dock.Children.Add($dot); [void]$dock.Children.Add($label)
    $line.Child = $dock; $line.Tag = $dot
    [void]$List.Children.Add($line)
    $Boxes.Nvidia[$Name] = $pick
    $pick
}
function Initialize-Nvidia {
    if (-not $HasNvidia) { return }
    $UI.NavNvidia.Visibility = 'Visible'
    foreach ($n in $NvidiaSettings) { [void](New-PickRow $UI.NvList $n.Name '' "Best for FPS: $($n.Best)" @($n.Options.Keys)) }
    $UI.NvGo.Add_Click({
        if ($Sync.Busy) { return }
        $picks = [ordered]@{}; foreach ($n in $NvidiaSettings) { if ($NvCurrent[$n.Name] -ne $n.Best -and @($n.Fine) -notcontains $NvCurrent[$n.Name]) { $picks[$n.Name] = $n.Best } }
        $changes = @()
        if ($picks.Count) { $changes += New-NvChange $picks $true }
        # each monitor to its own top speed; that is a Windows setting, done in the same click
        $rates = [ordered]@{}; foreach ($k in (Get-SlowMonitors)) { $rates[$k] = $Monitors[$k].Max }
        if ($rates.Count) { $changes += New-RateChange $rates }
        Show-Review $changes
    })
    $UI.NvBack.Add_Click({
        $saved = Read-Backup
        $changes = @('NvidiaMax', 'MaxRefresh' | Where-Object { $saved.ContainsKey($_) } | ForEach-Object { @{ Id = $_; On = $false } })
        Start-Tweaks $changes $true $true
    })
}
function Update-NvidiaPage {
    $State.Loading = $true
    Update-Monitors
    $left = 0
    for ($i = 0; $i -lt $NvidiaSettings.Count; $i++) {
        $n = $NvidiaSettings[$i]; $pick = $Boxes.Nvidia[$n.Name]; $now = Get-NvOption $n
        $NvCurrent[$n.Name] = $now
        # a value set elsewhere that is not one of ours stays selectable as "Custom"
        if ($now -eq 'Custom') { if (-not $pick.Items.Contains('Custom')) { $pick.Items.Insert(0, 'Custom') } } elseif ($pick.Items.Contains('Custom')) { $pick.Items.Remove('Custom') }
        $pick.SelectedItem = $now
        $best = $now -eq $n.Best -or @($n.Fine) -contains $now; if (-not $best) { $left++ }
        $UI.NvList.Children[$i].Tag.Visibility = if ($best) { 'Hidden' } else { 'Visible' }
    }
    $State.Loading = $false
    $Current['NvidiaMax'] = $left -eq 0
    $slow = @(Get-SlowMonitors).Count
    $UI.NvTitle.Text = if ($left) { 'Set up for maximum FPS' } else { 'Set for maximum FPS' }
    $UI.NvSub.Text = if ($left) { "$(Get-Plural $left 'setting') can be faster" } elseif ($slow) { "$(Get-Plural $slow 'monitor') can run faster" } else { 'Every setting is on its fastest choice' }
    $UI.NvGo.Visibility = if ($left -or $slow) { 'Visible' } else { 'Collapsed' }
    $saved = Read-Backup
    $UI.NvBack.Visibility = if ($saved.ContainsKey('NvidiaMax') -or $saved.ContainsKey('MaxRefresh')) { 'Visible' } else { 'Collapsed' }
}
# --- the pop-up that lists every change before it happens
function Show-Review($Changes) {
    $UI.ReviewList.Children.Clear(); $count = 0
    $add = {
        param($name, $value, $desc, $warn)
        $row = New-Object Windows.Controls.Border
        $row.BorderThickness = '0,0,0,1'; $row.Padding = '0,10,2,11'; $row.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty, 'Line')
        $stack = New-Object Windows.Controls.StackPanel; $dock = New-Object Windows.Controls.DockPanel
        $v = New-Text $value '' 'Accent'; $v.FontSize = 13; $v.FontWeight = 'SemiBold'; $v.Margin = '16,0,0,0'; [Windows.Controls.DockPanel]::SetDock($v, 'Right')
        $n = New-Text $name; $n.FontSize = 14; $n.TextWrapping = 'Wrap'
        [void]$dock.Children.Add($v); [void]$dock.Children.Add($n); [void]$stack.Children.Add($dock)
        if ($desc) { $color = 'Muted'; if ($warn) { $color = 'Warn' }; $d = New-Text $desc 'Quiet' $color; $d.Margin = '0,3,60,0'; [void]$stack.Children.Add($d) }
        $row.Child = $stack; [void]$UI.ReviewList.Children.Add($row)
    }
    $ends = @{ 'Restart' = 'Works after you restart the PC.'; 'Sign out' = 'Works after you sign out of Windows and back in.'; 'Explorer' = 'Works after Explorer restarts. The app offers to do that.' }
    foreach ($c in $Changes) {
        if ($c.Picks) { foreach ($n in $c.Picks.Keys) { & $add "NVIDIA: $n" "$($NvCurrent[$n]) to $($c.Picks[$n])" '' $false; $count++ }; continue }
        if ($c.Rows) { foreach ($k in $c.Rows.Keys) { & $add "$k, $($Monitors[$k].Width) x $($Monitors[$k].Height)" $c.Rows[$k] $(if ($c.Rates[$Monitors[$k].Device] -gt $Monitors[$k].Now) { 'If this screen flickers or goes black, you can put it back on the next step.' }) $false; $count++ }; continue }
        $t = $Tweaks | Where-Object { $_.Id -eq $c.Id }; $count++
        # "Turn off mouse acceleration: turn on" reads backwards, so names that are already an instruction say Apply
        $order = $t.Name -match '^(Turn|Stop|Open|Show|Send|Block|Remove|Align|Add|Combine|Shut) '
        $what = if ($order) { 'Undo' } else { 'Turn off' }; $desc = ''
        if ($c.On) { $what = if ($order) { 'Apply' } else { 'Turn on' }; $desc = $t.Desc }
        if ($ends[$t.After]) { $desc = "$desc $($ends[$t.After])".Trim() }
        & $add $t.Name $what $desc ([bool]($t.Caution -and $c.On))
    }
    $UI.ReviewTitle.Text = "Make $(if ($count -eq 1) { 'this change' } else { "these $count changes" })?"
    $UI.ReviewSub.Text = 'A restore point is made first, and you can undo this afterwards.'
    if (@($Changes | Where-Object { $_.Picks }).Count) { $UI.ReviewSub.Text += ' Reopen any running games to see the NVIDIA changes.' }
    $State.Review = $Changes
    $UI.ReviewScroll.ScrollToTop(); Show-Smooth 'Review' 0
    foreach ($p in [Windows.Media.ScaleTransform]::ScaleXProperty, [Windows.Media.ScaleTransform]::ScaleYProperty) { Move-Smooth $UI.ReviewScale $p 0.95 1 220 }
    [void]$UI.ReviewYes.Focus()
}
function Close-Review([bool]$Go) {
    $changes = $State.Review; $State.Review = $null; Hide-Smooth 'Review'
    if ($Go -and $changes) { Start-Tweaks $changes $true }
}
function Initialize-Apps {
    foreach ($g in $Apps.Keys) {
        $group = New-Group $g
        $wrap = New-Object Windows.Controls.WrapPanel
        foreach ($name in $Apps[$g].Keys) {
            $box = New-Check 'Tick' @{ Name = $name; Id = $Apps[$g][$name]; Search = $name.ToLower() }
            $box.Content = $name; $box.Width = 188; $box.Margin = '0,0,6,14'
            $box.Add_Checked({ Select-Changed }); $box.Add_Unchecked({ Select-Changed })
            [void]$wrap.Children.Add($box)
            $Boxes.Apps[$Apps[$g][$name]] = $box
        }
        [void]$group.Children.Add($wrap)
        [void]$UI.AppList.Children.Add($group)
    }
}
function Update-InstalledApps {
    Start-Work 'Get-InstalledIds' @{ Ids = @($Boxes.Apps.Keys) } -Quiet {
        param($ids)
        foreach ($id in $ids) { if ($Boxes.Apps.Contains("$id")) { $Boxes.Apps["$id"].Content = "$($Boxes.Apps["$id"].Tag.Name) (installed)" } }
    }
}
function Update-RemoveList {
    $UI.RemoveList.Children.Clear(); $Boxes.Remove.Clear()
    [void]$UI.RemoveList.Children.Add((New-Text 'Looking for preinstalled apps' 'Quiet'))
    Start-Work 'Get-RemovableApps' @{ Names = @($Removable.Keys) } -Quiet {
        param($found)
        $UI.RemoveList.Children.Clear()
        if (-not @($found).Count) { [void]$UI.RemoveList.Children.Add((New-Text 'None of the usual preinstalled apps are left on your account.' 'Quiet')); return }
        foreach ($id in (@($found) | Sort-Object { $Removable["$_"] })) {
            $box = New-Check 'Tick' @{ Name = $Removable["$id"]; Id = "$id" }
            $box.Add_Checked({ Select-Changed }); $box.Add_Unchecked({ Select-Changed })
            [void]$UI.RemoveList.Children.Add((New-Row $Removable["$id"] '' '' 'Muted' $box))
            $Boxes.Remove["$id"] = $box
        }
        Update-Bar
    }
}
function Update-StartupList {
    $UI.StartupList.Children.Clear()
    $items = @(Get-StartupItems)
    if (-not $items.Count) { [void]$UI.StartupList.Children.Add((New-Text 'Nothing opens at sign-in on this PC.' 'Quiet')); return }
    foreach ($i in $items) {
        $box = New-Check 'Switch' $i
        $box.IsChecked = $i.On
        $box.Add_Click({
            $on = [bool]$this.IsChecked
            try { Set-StartupItem $this.Tag $on; $word = 'off'; if ($on) { $word = 'on' }; Write-Log "Startup $($word): $($this.Tag.Label)" }
            catch { $this.IsChecked = -not $on; $State.Notice = [pscustomobject]@{ Message = "Could not change $($this.Tag.Label): $($_.Exception.Message)"; After = @(); Failed = 0 }; Update-Bar }
        })
        [void]$UI.StartupList.Children.Add((New-Row $i.Label $i.Command $i.Scope 'Muted' $box))
    }
}
function Initialize-Clean {
    foreach ($t in $CleanTargets) {
        $box = New-Check 'Tick' $t.Id
        $box.IsChecked = $t.On
        $box.Add_Checked({ Select-Changed }); $box.Add_Unchecked({ Select-Changed })
        $row = New-Row $t.Name $t.Desc 'Measuring' 'Text' $box
        [void]$UI.CleanList.Children.Add($row)
        $Boxes.Clean[$t.Id] = $box
    }
}
function Update-CleanSizes {
    Start-Work 'Get-CleanSizes' @{} -Quiet {
        param($found)
        for ($i = 0; $i -lt $CleanTargets.Count; $i++) {
            $id = $CleanTargets[$i].Id
            $hit = $found | Where-Object { $_.Id -eq $id }
            if (-not $hit) { continue }
            $Sizes[$id] = $hit.Bytes
            $text = Format-Size $hit.Bytes; if ($hit.Bytes -lt 0) { $text = 'Size unknown' }
            $UI.CleanList.Children[$i].Tag.Note.Text = $text
        }
        Update-Tiles
        Update-Bar
    }
}
function Initialize-Overview {
    foreach ($n in 'Update', 'Repair', 'Restore', 'Dns') { $UI["Job$n"].Add_Click({ Start-Work $this.Tag @{} }) }
    $UI.TileClean.Add_Click({ $UI.NavClean.IsChecked = $true })
    $UI.TileTweaks.Add_Click({ $UI.NavTweaks.IsChecked = $true; Select-Recommended })
    Start-Work 'Get-PcInfo' @{} -Quiet {
        param($info)
        $info = $info | Select-Object -Last 1
        if (-not $info) { $UI.PcLine.Text = 'Hardware details are not available. See Activity.'; return }
        if ($info.OtherUser) { $UI.UserNotice.Visibility = 'Visible' }
        $UI.PcLine.Text = @($info.Parts | Where-Object { $_ }) -join ',   '
        if (-not $UI.PcLine.Text) { $UI.PcLine.Text = 'Hardware details are not available on this PC.' }
        $UI.PcLine.ToolTip = $info.Detail
    }
    Update-CleanSizes
}
function Update-Tiles {
    $sum = 0; $known = $false
    foreach ($t in $CleanTargets) { if ($t.On -and $Sizes.ContainsKey($t.Id)) { $known = $true; $sum += [Math]::Max(0, $Sizes[$t.Id]) } }
    $UI.CleanTitle.Text = if (-not $known) { 'Measuring clutter' } elseif ($sum) { "$(Format-Size $sum) to free" } else { 'Nothing to clean' }
    $UI.TileClean.Visibility = if ($sum) { 'Visible' } else { 'Collapsed' }
    $left = @($Tweaks | Where-Object { $_.Rec -and $Boxes.Tweaks.Contains($_.Id) -and -not $Current[$_.Id] }).Count
    $UI.TweakTitle.Text = if ($left) { "$(Get-Plural $left 'tweak') ready" } else { 'Tuned up' }
    $UI.TweakSub.Text = if ($left) { 'Safe picks for this PC' } else { 'All recommended tweaks are on' }
    $UI.TileTweaks.Visibility = if ($left) { 'Visible' } else { 'Collapsed' }
}
function Select-Recommended { foreach ($t in $Tweaks) { if ($t.Rec -and $Boxes.Tweaks.Contains($t.Id)) { $Boxes.Tweaks[$t.Id].IsChecked = $true } } }
function Update-Chart {
    $cpu = [GlintNative]::Cpu(); $mem = [GlintNative]::Mem()
    $History.Cpu.Add($cpu); $History.Mem.Add($mem)
    foreach ($l in $History.Cpu, $History.Mem) { if ($l.Count -gt 62) { $l.RemoveAt(0) } }
    if ($State.Page -ne 'Overview' -or $Window.WindowState -eq 'Minimized') { return }
    $UI.CpuNow.Text = '{0:N0}%' -f $cpu; $UI.MemNow.Text = '{0:N0}%' -f $mem
    $w = $UI.Chart.ActualWidth; $h = $UI.Chart.ActualHeight
    if ($w -le 0) { return }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $UI.Chart.Clip = New-Object Windows.Media.RectangleGeometry (New-Object Windows.Rect 0, -14, ($w + 1), ($h + 14))
    # a short glide each second, not a constant one, so the graph stays cheap to draw; none while you are in another window
    if ($Motion -and $Window.IsActive -and $History.Cpu.Count -gt 1) { Move-Smooth $UI.ChartX $Slide.X ($w / 60) 0 400 0 30 }
    foreach ($id in 'Cpu', 'Mem') {
        $list = $History[$id]; $px = 0; $py = 0; $path = New-Object Text.StringBuilder
        for ($i = 0; $i -lt $list.Count; $i++) {
            $x = $w - ($list.Count - 1 - $i) * $w / 60; $y = $h - 2 - $list[$i] / 100 * ($h - 6)
            if ($i -eq 0) { [void]$path.AppendFormat($inv, 'M{0:F1},{1:F1}', $x, $y); $x0 = $x }
            else { $mid = ($px + $x) / 2; [void]$path.AppendFormat($inv, ' C{0:F1},{1:F1} {0:F1},{2:F1} {3:F1},{2:F1}', $mid, $py, $y, $x) }
            $px = $x; $py = $y
        }
        $shape = [Windows.Media.Geometry]::Parse($path.ToString())
        if ($id -eq 'Mem') { $UI.MemLine.Data = $shape; continue }
        $UI.CpuLine.Data = $shape; $UI.CpuGlow.Data = $shape
        $UI.CpuArea.Data = [Windows.Media.Geometry]::Parse($path.ToString() + [string]::Format($inv, ' L{0:F1},{1:F1} L{2:F1},{1:F1} Z', $w, $h, $x0))
    }
}
function Show-Page([string]$Name) {
    $row = 0; foreach ($b in $UI.NavOverview.Parent.Children) { if ($b.Name -eq "Nav$Name") { break }; if ($b.Visibility -eq 'Visible') { $row++ } }
    Move-Smooth $UI.NavY $Slide.Y $UI.NavY.Y (44 * $row) 260
    if ($Name -ne $State.Page) { Enter-Smooth $UI["Page$Name"] 12 240 }
    $State.Page = $Name
    if (-not $Sync.Busy) { $State.Notice = $null }
    $State.Confirm = $false
    foreach ($p in 'Overview', 'Tweaks', 'Nvidia', 'Apps', 'Remove', 'Startup', 'Clean', 'Activity') {
        $UI["Page$p"].Visibility = if ($p -eq $Name) { 'Visible' } else { 'Collapsed' }
    }
    if ($Name -eq 'Startup') { Update-StartupList }
    if ($Name -eq 'Overview') { Update-Tiles }
    if (-not $State.Loaded[$Name]) {
        $State.Loaded[$Name] = $true
        switch ($Name) { 'Apps' { Update-InstalledApps } 'Remove' { Update-RemoveList } }
    }
    Update-Bar
}
function Search-List($List, [string]$Query, [string]$Tab) {
    # with no search text, tweaks show one tab at a time; a search looks through all of them
    $q = $Query.Trim().ToLower()
    foreach ($group in $List.Children) {
        $any = $false
        $items = @($group.Children)
        if ($items[-1] -is [Windows.Controls.WrapPanel]) { $items = @($items[-1].Children) } else { $items = @($items | Select-Object -Skip 1) }
        foreach ($i in $items) { $hit = -not $q -or $i.Tag.Search.Contains($q); $i.Visibility = if ($hit) { 'Visible' } else { 'Collapsed' }; if ($hit) { $any = $true } }
        if ($Tab) {
            if (-not $q) { $any = $group.Tag -eq $Tab }
            $group.Children[0].Visibility = if ($q) { 'Visible' } else { 'Collapsed' }
        }
        $group.Visibility = if ($any) { 'Visible' } else { 'Collapsed' }
    }
}
function Restart-Explorer {
    $session = (Get-Process -Id $PID).SessionId
    Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session } | Stop-Process -Force
    Start-Sleep -Milliseconds 1500      # Windows normally brings it back by itself
    if (-not (Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session })) {
        $keep = $env:PSExecutionPolicyPreference; $env:PSExecutionPolicyPreference = $null
        Start-Process explorer.exe
        $env:PSExecutionPolicyPreference = $keep
    }
    Write-Log 'Explorer restarted'
}
function Start-Tweaks($Changes, [bool]$Point, [bool]$Undoing) {
    $State.Retry = $Changes
    Start-Work 'Invoke-TweakJob' @{ Changes = $Changes; RestorePoint = $Point; Undoing = $Undoing } {
        param($r)
        $last = $r | Select-Object -Last 1
        # keep the choices on screen when nothing was attempted
        if ($last.NoPoint) { return }
        Sync-Tweaks; Update-Tiles
        foreach ($c in $State.Retry) {
            if ($c.Id -eq 'MaxRefresh' -or ($c.Id -eq 'NvidiaMax' -and -not $c.Best)) { continue }
            if ([bool]$c.On -ne [bool]$Current[$c.Id] -and -not $last.Failed) {
                $name = ($Tweaks | Where-Object { $_.Id -eq $c.Id }).Name
                Write-Log "Checked afterwards: $name did not switch $(if ($c.On) { 'on' } else { 'off' }) fully. Windows, the driver or a work policy may be overriding it."
            }
        }
        if ($last.Trial) {
            $State.Trial = @(($last.Undo | Where-Object { $_.Id -eq 'MaxRefresh' }).Before)
            $State.TrialOthers = @(Get-TrialOthers)
            $State.TrialEnd = (Get-Date).AddSeconds(20)
        }
    }
}
# Monitors other than the main one that were changed in the step being checked, as long as the main one was too.
function Get-TrialOthers {
    $now = @([GlintGraphics]::Displays()); $moved = @($State.Trial | Where-Object { $b = $_; $now | Where-Object { $_.Device -eq $b.Device -and $_.Now -ne $b.Hz } })
    $main = ($now | Where-Object { $_.Main } | Select-Object -First 1).Device
    if (@($moved | Where-Object { $_.Device -eq $main }).Count) { @($moved | Where-Object { $_.Device -ne $main }) }
}
function Stop-Trial([string]$Answer) {
    $others = @($State.TrialOthers); $State.TrialEnd = $null
    if ($Answer -eq 'keep') { Start-Work 'Invoke-KeepRates' @{} -Quiet }
    elseif ($Answer -eq 'main') {
        # remember, so the one-click button does not push that monitor to the same speed again
        [IO.File]::WriteAllLines($SkipFile, [string[]]@(@(Get-Skipped) + @($others | ForEach-Object { $o = $_; $d = [GlintGraphics]::Displays() | Where-Object { $_.Device -eq $o.Device }; "$($d.Device) $($d.Max)" }) | Where-Object { $_ } | Select-Object -Unique))
        Start-Tweaks @(@{ Id = 'MaxRefresh'; On = $false; Before = $others; Keep = $true }) $false $true
    }
    else { Start-Tweaks @(@{ Id = 'MaxRefresh'; On = $false; Before = $State.Trial }) $false $true }
    Update-Bar
}
function Invoke-BarUndo {
    if ($Sync.Busy) { return }
    if ($State.TrialEnd) { Stop-Trial 'main'; return }
    if (-not $State.Notice) { return }
    Start-Tweaks @($State.Notice.Undo) $false $true
}
function Invoke-BarYes {
    if ($Sync.Busy) { return }
    if ($State.TrialEnd) { Stop-Trial 'keep'; return }
    if ($State.Notice -and $State.Notice.NoPoint) { Start-Tweaks $State.Retry $false; return }
    if ($State.Notice) {
        $explorer = @($State.Notice.After) -contains 'Explorer'
        $State.Notice = $null
        if ($explorer) { Restart-Explorer } else { $UI.NavActivity.IsChecked = $true }
        Update-Bar; return
    }
    $ids = Get-Picked $State.Page
    switch ($State.Page) {
        'Tweaks' {
            $changes = @(foreach ($id in $ids) { @{ Id = $id; On = [bool]$Boxes.Tweaks[$id].IsChecked } })
            Show-Review $changes
        }
        'Nvidia' {
            $picks = [ordered]@{}; $rates = [ordered]@{}
            foreach ($n in $ids) { $v = "$($Boxes.Nvidia[$n].SelectedItem)"; if ($Monitors.Contains($n)) { $rates[$n] = [int]($v -replace ' Hz', '') } else { $picks[$n] = $v } }
            $changes = @()
            if ($picks.Count) { $changes += New-NvChange $picks $false }
            if ($rates.Count) { $changes += New-RateChange $rates }
            Show-Review $changes
        }
        'Apps' {
            $wanted = @(foreach ($id in $ids) { $Boxes.Apps[$id].Tag })
            Start-Work 'Invoke-InstallJob' @{ Wanted = $wanted } { $n = $State.Notice; $page = $State.Page; $State.Page = 'Apps'; Clear-Picks; $State.Page = $page; $State.Notice = $n; Update-InstalledApps }
        }
        'Remove' {
            if (-not $State.Confirm) { $State.Confirm = $true; Update-Bar; return }
            $wanted = @(foreach ($id in $ids) { $Boxes.Remove[$id].Tag })
            Start-Work 'Invoke-RemoveJob' @{ Wanted = $wanted } { Update-RemoveList }
        }
        'Clean' {
            if ($ids -contains 'Recycle' -and -not $State.Confirm) { $State.Confirm = $true; Update-Bar; return }
            Start-Work 'Invoke-CleanJob' @{ Ids = $ids } { Update-CleanSizes }
        }
    }
}
function Invoke-BarNo {
    if ($Sync.Busy) { $Sync.Cancel = $true; Update-Bar; return }
    if ($State.TrialEnd) { Stop-Trial 'back'; return }
    if ($State.Notice)  { $State.Notice = $null; Update-Bar; return }
    if ($State.Confirm) { $State.Confirm = $false; Update-Bar; return }
    Clear-Picks
}

# --- events
foreach ($n in 'Overview', 'Tweaks', 'Nvidia', 'Apps', 'Remove', 'Startup', 'Clean', 'Activity') { $UI["Nav$n"].Add_Checked({ Show-Page $this.Name.Substring(3) }) }
$UI.MinBtn.Add_Click({ $Window.WindowState = 'Minimized' })
$UI.MaxBtn.Add_Click({ $Window.WindowState = if ($Window.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' } })
$UI.CloseBtn.Add_Click({ $Window.Close() })
$Window.Add_StateChanged({ $UI.Root.Margin = if ($Window.WindowState -eq 'Maximized') { '7' } else { '0' } })
$UI.BarYes.Add_Click({ Invoke-BarYes })
$UI.BarNo.Add_Click({ Invoke-BarNo })
$UI.ReviewYes.Add_Click({ Close-Review $true })
$UI.ReviewNo.Add_Click({ Close-Review $false })
$Window.Add_PreviewKeyDown({ if ($_.Key -eq 'Escape' -and $State.Review) { $_.Handled = $true; Close-Review $false } })
# Coming back from Windows Settings or NVIDIA Control Panel: read everything again, unless choices are waiting to be applied.
function Update-FromWindows {
    if ($Sync.Busy -or $State.TrialEnd -or $State.Review -or ((Get-Date) - $State.LastRead).TotalSeconds -lt 2) { return }
    if (@(Get-Picked 'Tweaks').Count -or ($HasNvidia -and @(Get-Picked 'Nvidia').Count)) { return }
    Sync-Tweaks; Update-Tiles
    if ($State.Page -eq 'Startup') { Update-StartupList }
}
$Window.Add_Activated({ Update-FromWindows })
$UI.BarUndo.Add_Click({ Invoke-BarUndo })
$UI.UndoAllBtn.Add_Click({
    if ($Sync.Busy) { return }
    $saved = Read-Backup
    if ($saved.Count) { Start-Work 'Invoke-UndoAllJob' @{} { Sync-Tweaks; Update-Tiles } }
    else { $State.Notice = [pscustomobject]@{ Message = 'Nothing to undo. This app has not changed any settings.'; After = @(); Failed = 0 }; Update-Bar }
})
$UI.RestoreBtn.Add_Click({ Start-Process (Join-Path $env:SystemRoot 'System32\rstrui.exe') })
$UI.TweakSearch.Add_TextChanged({ Search-List $UI.TweakList $UI.TweakSearch.Text $State.Tab })
foreach ($n in 'Speed', 'Graphics', 'Privacy', 'Desktop', 'Disk') { $UI["Tab$n"].Add_Checked({ $State.Tab = $this.Tag; $UI.TweakSearch.Text = ''; Search-List $UI.TweakList '' $State.Tab; $UI.TweakScroll.ScrollToTop(); Enter-Smooth $UI.TweakList 8 200 }) }
$UI.AppSearch.Add_TextChanged({ Search-List $UI.AppList $UI.AppSearch.Text '' })
$UI.RecBtn.Add_Click({ Select-Recommended })
$UI.LogBtn.Add_Click({ if (Test-Path -LiteralPath $LogFile) { Start-Process notepad.exe "`"$LogFile`"" } })
$Window.Add_SourceInitialized({ [GlintNative]::Frame((New-Object Windows.Interop.WindowInteropHelper $Window).Handle) })
$Window.Add_Loaded({ [void]$Window.Dispatcher.BeginInvoke([Action]{ [GlintNative]::Reveal((New-Object Windows.Interop.WindowInteropHelper $Window).Handle) }) })
if ($Motion) { $UI.Logo.Opacity = 0 }
$Window.Add_ContentRendered({ Start-LogoGlint })
$Window.Dispatcher.Add_UnhandledException({
    $_.Handled = $true
    Write-Log "Interface error: $($_.Exception.GetBaseException().Message)"
})
$Window.Add_Closing({
    if ($State.TrialEnd) { [GlintGraphics]::ReloadSaved() }   # never confirmed, so do not leave it on
    if ($Sync.Busy) {
        $_.Cancel = $true
        $answer = [Windows.MessageBox]::Show("$AppName is still working. Closing now could leave a job half done.`n`nStop after the current step?", $AppName, 'YesNo')
        if ($answer -eq 'Yes') { $Sync.Cancel = $true }
    }
})
$Timer = New-Object Windows.Threading.DispatcherTimer
$Timer.Interval = [TimeSpan]::FromMilliseconds(250)
$Ticks = @{ N = 0 }
$OnTick = {
    try {
        $line = $null; $new = New-Object Text.StringBuilder
        while ($Sync.Log.TryDequeue([ref]$line)) { [void]$new.AppendLine($line) }
        if ($new.Length) {
            $UI.LogBox.AppendText($new.ToString()); $UI.LogBox.ScrollToEnd()
            [IO.File]::AppendAllText($LogFile, $new.ToString())
        }
        Complete-Work
        if ($Sync.Busy) { Update-Bar }
        elseif ($State.TrialEnd) { if ((Get-Date) -ge $State.TrialEnd) { Stop-Trial 'back' } else { Update-Bar } }
        if ($Ticks.N++ % 4 -eq 0) { Update-Chart }
    } catch { $UI.LogBox.AppendText("Interface error: $($_.Exception.Message)`r`n") }
}
$Timer.Add_Tick($OnTick)

# --- start
if ($Build -lt 17763) { [void][Windows.MessageBox]::Show("$AppName needs Windows 10 version 1809 or later, or Windows 11.", $AppName); return }
$Mutex = New-Object Threading.Mutex $false, "Local\$AppName-tune-up"
$First = $true
try { $First = $Mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $First = $true }
if (-not $First) { [void][Windows.MessageBox]::Show("$AppName is already open.", $AppName); return }
try {
    if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 2MB) { Move-Item -LiteralPath $LogFile -Destination "$LogFile.old" -Force }
    [IO.File]::AppendAllText($LogFile, "`r`n--- $(Get-Date -Format 'yyyy-MM-dd HH:mm')`r`n")
    Initialize-Nvidia; Initialize-Tweaks; Initialize-Apps; Initialize-Clean; Initialize-Overview
    $UI.TabSpeed.IsChecked = $true
    $UI.NavOverview.IsChecked = $true
    $Timer.Start()
    [void]$Window.ShowDialog()
} catch {
    [void][Windows.MessageBox]::Show("$AppName could not start.`n`n$($_.Exception.Message)`n$($_.ScriptStackTrace)", $AppName)
} finally { $Timer.Stop(); $Mutex.ReleaseMutex() }
# endregion
