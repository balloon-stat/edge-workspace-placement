$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms

try {
    $scriptPath = Join-Path $PSScriptRoot 'Open-EdgeWorkspaces.ps1'
    if (-not (Test-Path -LiteralPath $scriptPath)) {
        throw "Open-EdgeWorkspaces.ps1 が見つかりません: $scriptPath"
    }

    $desktopPath = [System.Environment]::GetFolderPath('Desktop')
    $shortcutPath = Join-Path $desktopPath 'Edgeワークスペース配置.lnk'
    $powershellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = $powershellPath
    $shortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $scriptPath
    $shortcut.WorkingDirectory = $PSScriptRoot
    $shortcut.Description = 'Edgeのワークスペースをディスプレイ1とディスプレイ2へ配置します'

    $edgeCandidates = @()
    foreach ($basePath in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:LOCALAPPDATA)) {
        if ($basePath) {
            $edgeCandidates += Join-Path $basePath 'Microsoft\Edge\Application\msedge.exe'
        }
    }
    foreach ($edgePath in $edgeCandidates) {
        if ($edgePath -and (Test-Path -LiteralPath $edgePath)) {
            $shortcut.IconLocation = "$edgePath,0"
            break
        }
    }

    $shortcut.Save()

    [System.Windows.Forms.MessageBox]::Show(
        "デスクトップに「Edgeワークスペース配置」ショートカットを作成しました。",
        'Edgeワークスペース配置',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
}
catch {
    [System.Windows.Forms.MessageBox]::Show(
        ("ショートカットを作成できませんでした。`n" + $_.Exception.Message),
        'Edgeワークスペース配置',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    exit 1
}
