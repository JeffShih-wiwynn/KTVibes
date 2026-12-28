param([switch]$BackgroundLaunch)
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$appDir = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$cmdPath = Join-Path $appDir 'KTVibes.cmd'
$iconPath = Join-Path $appDir 'KTVibes.ico'
$portPath = Join-Path $appDir 'cache\server-port'
$logDir = Join-Path $appDir 'logs'
$logPath = Join-Path $logDir 'ktvibes.log'
$null = New-Item -ItemType Directory -Force -Path $logDir
$server = $null

function Get-KTVibesUrl {
    $port = 8765
    if (Test-Path -LiteralPath $portPath -PathType Leaf) {
        try {
            $raw = ([string](Get-Content -LiteralPath $portPath -Raw -ErrorAction Stop)).Trim()
            $parsed = 0
            if ([int]::TryParse($raw, [ref]$parsed) -and $parsed -ge 1 -and $parsed -le 65535) {
                $port = $parsed
            }
        } catch { }
    }
    return "http://localhost:$port"
}

function Start-KTVibes {
    foreach ($oldLog in @((Join-Path $logDir 'ktvibes.log.1'), (Join-Path $logDir 'ktvibes.log.2'))) {
        if ((Test-Path -LiteralPath $oldLog) -and (Get-Item -LiteralPath $oldLog).Length -gt 5MB) {
            Remove-Item -LiteralPath $oldLog -Force
        }
    }
    if ((Test-Path -LiteralPath $logPath) -and (Get-Item -LiteralPath $logPath).Length -ge 5MB) {
        $second = Join-Path $logDir 'ktvibes.log.2'
        $first = Join-Path $logDir 'ktvibes.log.1'
        Remove-Item -LiteralPath $second -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $first) { Move-Item -LiteralPath $first -Destination $second -Force }
        Move-Item -LiteralPath $logPath -Destination $first -Force
    }
    $start = New-Object System.Diagnostics.ProcessStartInfo
    $start.FileName = $env:ComSpec
    $start.Arguments = '/c ""' + $cmdPath + '" >> "' + $logPath + '" 2>&1"'
    $start.WorkingDirectory = $appDir
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $script:server = [System.Diagnostics.Process]::Start($start)
}

function Stop-KTVibes {
    if ($script:server) {
        if (-not $script:server.HasExited) {
            & taskkill.exe /PID $script:server.Id /T /F 2>$null | Out-Null
        }
        $script:server.Dispose()
        $script:server = $null
    }
}

$startupKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Run')
$launchAtLogin = $startupKey -and $startupKey.GetValue('KTVibes')
if ($startupKey) { $startupKey.Dispose() }
if ($BackgroundLaunch) { $env:KTVIBES_OPEN_BROWSER = '0' }

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$openItem = $menu.Items.Add('Open Player')
$openItem.add_Click({ Start-Process (Get-KTVibesUrl) })
$logsItem = $menu.Items.Add('Show Logs')
$logsItem.add_Click({
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $viewer = Join-Path $PSScriptRoot 'show-logs.ps1'
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $viewer + '" -LogPath "' + $logPath + '"'
    Start-Process -FilePath $powershell -ArgumentList $arguments -WindowStyle Normal
})
[void]$menu.Items.Add('-')
$loginItem = New-Object System.Windows.Forms.ToolStripMenuItem('Launch at Login')
$loginItem.CheckOnClick = $true
$loginItem.Checked = [bool]$launchAtLogin
$loginItem.add_Click({
    $key = $null
    try {
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\Microsoft\Windows\CurrentVersion\Run')
        if ($loginItem.Checked) {
            $key.SetValue('KTVibes', '"' + (Join-Path $appDir 'KTVibes.exe') + '" --background', [Microsoft.Win32.RegistryValueKind]::String)
        } else {
            $key.DeleteValue('KTVibes', $false)
        }
    } catch {
        $loginItem.Checked = -not $loginItem.Checked
        [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'KTVibes') | Out-Null
    } finally {
        if ($key) { $key.Dispose() }
    }
})
[void]$menu.Items.Add($loginItem)
[void]$menu.Items.Add('-')
$quitItem = $menu.Items.Add('Quit')
$quitItem.add_Click({ Stop-KTVibes; $notify.Visible = $false; $context.ExitThread() })

$context = New-Object System.Windows.Forms.ApplicationContext
$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Text = 'KTVibes'
$notify.Icon = New-Object System.Drawing.Icon($iconPath)
$notify.ContextMenuStrip = $menu
$notify.Visible = $true
$notify.add_DoubleClick({ Start-Process (Get-KTVibesUrl) })
try {
    Start-KTVibes
    [System.Windows.Forms.Application]::Run($context)
} finally {
    Stop-KTVibes
    $notify.Visible = $false
    $notify.Dispose()
    $menu.Dispose()
    $context.Dispose()
}
