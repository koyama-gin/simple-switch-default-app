<#
.SYNOPSIS
    Toggle the Windows 11 default browser between Google Chrome and Microsoft Edge.
#>

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

$httpsUserChoicePath = 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice'

function Get-CurrentBrowserProgId {
    try {
        $item = Get-ItemProperty -Path $httpsUserChoicePath -ErrorAction Stop
        return $item.ProgId
    } catch {
        return $null
    }
}

function Show-Notification {
    param(
        [string]$Title,
        [string]$Message,
        [System.Windows.Forms.ToolTipIcon]$Icon = [System.Windows.Forms.ToolTipIcon]::Info
    )
    try {
        $notify = New-Object System.Windows.Forms.NotifyIcon
        $notify.Icon = [System.Drawing.SystemIcons]::Information
        $notify.Visible = $true
        $notify.ShowBalloonTip(2500, $Title, $Message, $Icon)
        Start-Sleep -Milliseconds 2800
        $notify.Dispose()
    } catch {
        # Ignore notification errors in headless/restricted environments
    }
}

function Find-SetDefaultButton {
    param([System.Windows.Automation.AutomationElement]$Window)

    $btnType = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
        [System.Windows.Automation.ControlType]::Button
    )
    $buttons = $Window.FindAll([System.Windows.Automation.TreeScope]::Descendants, $btnType)
    foreach ($btn in $buttons) {
        $id = $btn.Current.AutomationId
        $name = $btn.Current.Name
        if ($id -eq 'SystemSettings_DefaultApps_SetDefault_Button' -or
            $name -eq 'Set default' -or
            $name -eq 'Đặt làm mặc định') {
            return $btn
        }
    }
    return $null
}

$currentProgId = Get-CurrentBrowserProgId

if ($currentProgId -eq 'ChromeHTML') {
    $targetName = 'Microsoft Edge'
    $encodedApp = 'Microsoft%20Edge'
    $targetProgId = 'MSEdgeHTM'
} else {
    $targetName = 'Google Chrome'
    $encodedApp = 'Google%20Chrome'
    $targetProgId = 'ChromeHTML'
}

$settingsWasRunning = $null -ne (Get-Process -Name SystemSettings -ErrorAction SilentlyContinue)

# Open Windows 11 Default Apps directly to the target browser
Start-Process "ms-settings:defaultapps?registeredAppMachine=$encodedApp"

$root = [System.Windows.Automation.AutomationElement]::RootElement
$frameCond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ClassNameProperty,
    'ApplicationFrameWindow'
)

$settingsWindow = $null
$setDefaultBtn = $null
$deadline = (Get-Date).AddSeconds(10)

while ((Get-Date) -lt $deadline) {
    $windows = $root.FindAll([System.Windows.Automation.TreeScope]::Children, $frameCond)
    foreach ($win in $windows) {
        $btn = Find-SetDefaultButton -Window $win
        if ($null -ne $btn) {
            $settingsWindow = $win
            $setDefaultBtn = $btn
            break
        }
    }
    if ($null -ne $setDefaultBtn) { break }
    Start-Sleep -Milliseconds 200
}

if ($null -eq $setDefaultBtn) {
    Show-Notification -Title 'Switch Default Browser' `
        -Message "Could not find 'Set default' button for $targetName. Please click it manually." `
        -Icon ([System.Windows.Forms.ToolTipIcon]::Warning)
    exit 1
}

if ($setDefaultBtn.Current.IsEnabled) {
    $invokePattern = $setDefaultBtn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
    $invokePattern.Invoke()

    # Wait briefly for Windows to update UserChoice
    $verifyDeadline = (Get-Date).AddSeconds(3)
    while ((Get-Date) -lt $verifyDeadline) {
        if ((Get-CurrentBrowserProgId) -eq $targetProgId) { break }
        Start-Sleep -Milliseconds 150
    }
}

# Close Settings if we opened it (or close the Settings window cleanly)
if ($null -ne $settingsWindow) {
    try {
        $winPattern = $settingsWindow.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern)
        $winPattern.Close()
    } catch {
        if (-not $settingsWasRunning) {
            Get-Process -Name SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        }
    }
}

$finalProgId = Get-CurrentBrowserProgId
if ($finalProgId -eq $targetProgId) {
    Show-Notification -Title 'Default Browser Switched' -Message "Now using: $targetName"
} else {
    Show-Notification -Title 'Switch Default Browser' `
        -Message "Attempted switch to $targetName (current: $finalProgId)." `
        -Icon ([System.Windows.Forms.ToolTipIcon]::Warning)
}
