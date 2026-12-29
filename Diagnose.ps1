$ErrorActionPreference = 'Continue'
$lines = New-Object 'System.Collections.Generic.List[string]'

function Add-Line {
    param([string]$Text = '')
    $lines.Add($Text)
}

function Read-TextFileShared {
    param([string]$Path)
    $stream = [System.IO.File]::Open(
        $Path,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read,
        [System.IO.FileShare]::ReadWrite)
    try {
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8, $true)
        try { return $reader.ReadToEnd() }
        finally { $reader.Dispose() }
    }
    finally { $stream.Dispose() }
}

Add-Line 'Edgeワークスペース診断結果'
Add-Line ('日時: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Add-Line ''

$edgeCandidates = @()
foreach ($basePath in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:LOCALAPPDATA)) {
    if ($basePath) {
        $edgeCandidates += Join-Path $basePath 'Microsoft\Edge\Application\msedge.exe'
    }
}
foreach ($edgePath in $edgeCandidates) {
    if (Test-Path -LiteralPath $edgePath) {
        $version = (Get-Item -LiteralPath $edgePath).VersionInfo.FileVersion
        Add-Line "Edge: $edgePath"
        Add-Line "Edgeバージョン: $version"
        break
    }
}
Add-Line ''

$userDataPath = Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data'
Add-Line "ユーザーデータ: $userDataPath"
if (-not (Test-Path -LiteralPath $userDataPath)) {
    Add-Line 'ユーザーデータフォルダーがありません。'
}
else {
    $profileDirectories = Get-ChildItem -LiteralPath $userDataPath -Directory -ErrorAction SilentlyContinue
    foreach ($profileDirectory in $profileDirectories) {
        $workspacesPath = Join-Path $profileDirectory.FullName 'Workspaces'
        $profileCachePath = Join-Path $profileDirectory.FullName 'WorkspacesCache'
        $levelDbPath = Join-Path $profileDirectory.FullName 'Sync Data\LevelDB'
        if (-not (Test-Path -LiteralPath $workspacesPath) -and
            -not (Test-Path -LiteralPath $profileCachePath) -and
            -not (Test-Path -LiteralPath $levelDbPath)) {
            continue
        }

        Add-Line ''
        Add-Line "プロファイル: $($profileDirectory.Name)"

        $files = @()
        if (Test-Path -LiteralPath $workspacesPath) {
            $files += @(Get-ChildItem -LiteralPath $workspacesPath -File -Recurse -ErrorAction SilentlyContinue)
        }
        if (Test-Path -LiteralPath $profileCachePath) {
            $files += Get-Item -LiteralPath $profileCachePath
        }

        if (Test-Path -LiteralPath $levelDbPath) {
            $levelDbFiles = @(Get-ChildItem -LiteralPath $levelDbPath -File -ErrorAction SilentlyContinue)
            Add-Line "  Sync Data\LevelDB: $($levelDbFiles.Count) ファイル"
            foreach ($levelDbFile in $levelDbFiles) {
                Add-Line ("    {0} / {1} bytes / 更新 {2}" -f `
                    $levelDbFile.Name, $levelDbFile.Length,
                    $levelDbFile.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))
            }
        }

        if ($files.Count -eq 0) {
            Add-Line '  Workspacesフォルダー内にファイルがありません。'
            continue
        }

        foreach ($file in $files) {
            $relativePath = $file.FullName.Substring($profileDirectory.FullName.Length).TrimStart('\')
            Add-Line ("  ファイル: {0} / {1} bytes / 更新 {2}" -f `
                $relativePath, $file.Length, $file.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))

            if ($file.Name -notin @('WorkspacesCache', 'Workspaces', 'workspaces.json') -and
                $file.Name -notlike 'workspace_cache_*') {
                continue
            }

            try {
                $json = Read-TextFileShared -Path $file.FullName | ConvertFrom-Json
                if ($json -is [System.Array]) {
                    Add-Line "    JSON: 配列（$($json.Count) 件）"
                    $items = @($json)
                }
                else {
                    $keys = @($json.PSObject.Properties | ForEach-Object { $_.Name })
                    Add-Line ('    JSONの最上位キー: ' + ($keys -join ', '))
                    $items = @()
                    foreach ($propertyName in @('workspaces', 'workspaceList', 'items')) {
                        $property = $json.PSObject.Properties[$propertyName]
                        if ($null -ne $property -and $null -ne $property.Value) {
                            if ($property.Value -is [System.Array]) {
                                $items += @($property.Value)
                            }
                            elseif ($property.Value -is [pscustomobject]) {
                                foreach ($childProperty in $property.Value.PSObject.Properties) {
                                    if ($childProperty.Value -is [pscustomobject]) {
                                        $items += $childProperty.Value
                                    }
                                }
                            }
                        }
                    }
                }

                if ($items.Count -eq 0) {
                    Add-Line '    ワークスペース候補: なし'
                }
                foreach ($item in $items) {
                    $itemKeys = @($item.PSObject.Properties | ForEach-Object { $_.Name })
                    $name = $null
                    $id = $null
                    foreach ($propertyName in @('name', 'workspaceName', 'displayName', 'title')) {
                        $property = $item.PSObject.Properties[$propertyName]
                        if ($null -ne $property -and $property.Value) {
                            $name = [string]$property.Value
                            break
                        }
                    }
                    foreach ($propertyName in @('id', 'workspaceId', 'guid', 'workspaceGuid')) {
                        $property = $item.PSObject.Properties[$propertyName]
                        if ($null -ne $property -and $property.Value) {
                            $id = [string]$property.Value
                            break
                        }
                    }
                    Add-Line ("    候補: name={0} / id={1} / キー={2}" -f `
                        $name, $id, ($itemKeys -join ', '))
                }
            }
            catch {
                Add-Line ('    JSONとして読めません: ' + $_.Exception.Message)
            }
        }
    }
}

$resultPath = Join-Path $PSScriptRoot 'Diagnose-Result.txt'
$lines | Set-Content -LiteralPath $resultPath -Encoding UTF8
Start-Process -FilePath 'notepad.exe' -ArgumentList ('"{0}"' -f $resultPath)
