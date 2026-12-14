[CmdletBinding()]
param(
    [switch]$Pull,
    [switch]$DryRun,
    [string[]]$Target,
    [string]$OpenCodeProxy = "http://127.0.0.1:7890"
)

$ErrorActionPreference = "Stop"

$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$RepoRoot = [System.IO.Path]::GetFullPath($PSScriptRoot)
$ConfigFile = Join-Path $RepoRoot "targets.json"
$FastIoRepoUrl = "https://github.com/Edmund724/agy-fast-io.git"

function Write-Action {
    param(
        [Parameter(Mandatory)] [string]$Message
    )
    if ($DryRun) {
        Write-Host "[DRY-RUN] $Message" -ForegroundColor DarkYellow
    } else {
        Write-Host $Message
    }
}

function Invoke-Native {
    param(
        [Parameter(Mandatory)] [scriptblock]$Command,
        [Parameter(Mandatory)] [string]$ErrorMessage
    )
    $global:LASTEXITCODE = 0
    & $Command
    if ($LASTEXITCODE -ne 0) {
        throw "$ErrorMessage (退出码: $LASTEXITCODE)"
    }
}

function Expand-UserPath {
    param(
        [Parameter(Mandatory)] [string]$Path
    )
    if ($Path -eq "~") {
        $expanded = $HOME
    } elseif ($Path -match '^~[\\/]') {
        $relative = $Path.Substring(2).Replace('/', '\')
        $expanded = Join-Path $HOME $relative
    } else {
        $expanded = $Path.Replace('/', '\')
    }
    return [System.IO.Path]::GetFullPath($expanded)
}

function Normalize-ComparePath {
    param(
        [Parameter(Mandatory)] [string]$Path
    )
    $clean = $Path.Trim()
    if ($clean.StartsWith("\??\")) {
        $clean = $clean.Substring(4)
    }
    if ($clean.Length -gt 3) {
        $clean = $clean.TrimEnd('\', '/')
    }
    return $clean
}

function Get-ReparseTargets {
    param(
        [Parameter(Mandatory)] $Item
    )
    if (-not ($Item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
        return @()
    }
    return @($Item.Target | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { Normalize-ComparePath $_ })
}

function Test-LinkToTarget {
    param(
        [Parameter(Mandatory)] $Item,
        [Parameter(Mandatory)] [string]$ExpectedTarget
    )
    $targets = Get-ReparseTargets -Item $Item
    if ($targets.Count -eq 0) {
        return $false
    }
    $normExpected = Normalize-ComparePath $ExpectedTarget
    return [bool]($targets | Where-Object { $_ -ieq $normExpected })
}

function Remove-JunctionSafe {
    param(
        [Parameter(Mandatory)] [string]$LinkPath,
        [Parameter(Mandatory)] [string]$Reason
    )
    if ($DryRun) {
        Write-Action "将移除目录联接 ($Reason): $LinkPath"
        return
    }
    Invoke-Native { cmd /c rmdir "$LinkPath" } "移除目录联接失败: $LinkPath"
    Write-Action "已移除目录联接 ($Reason): $LinkPath"
}

function New-JunctionSafe {
    param(
        [Parameter(Mandatory)] [string]$LinkPath,
        [Parameter(Mandatory)] [string]$TargetPath
    )
    if (-not (Test-Path -LiteralPath $TargetPath)) {
        throw "联接目标目录不存在: $TargetPath"
    }
    if ($DryRun) {
        Write-Action "将创建目录联接: $LinkPath -> $TargetPath"
        return
    }
    $parentDir = Split-Path -Parent $LinkPath
    if (-not (Test-Path -LiteralPath $parentDir)) {
        New-Item -ItemType Directory -Force -Path $parentDir | Out-Null
    }
    Invoke-Native { cmd /c mklink /J "$LinkPath" "$TargetPath" | Out-Null } "创建目录联接失败: $LinkPath -> $TargetPath"
    Write-Action "已创建目录联接: $LinkPath -> $TargetPath"
}

function Set-DirectoryJunction {
    param(
        [Parameter(Mandatory)] [string]$LinkPath,
        [Parameter(Mandatory)] [string]$TargetPath,
        [string]$BackupRoot
    )
    if (-not (Test-Path -LiteralPath $TargetPath)) {
        throw "联接目标目录不存在: $TargetPath"
    }
    $existing = Get-Item -LiteralPath $LinkPath -Force -ErrorAction SilentlyContinue
    if ($existing) {
        if (Test-LinkToTarget -Item $existing -ExpectedTarget $TargetPath) {
            return
        }
        if ($existing.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            Remove-JunctionSafe -LinkPath $LinkPath -Reason "更新联接目标"
        } elseif ($BackupRoot) {
            $leaf = Split-Path -Leaf $LinkPath
            $backupPath = Join-Path $BackupRoot "$leaf.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
            if ($DryRun) {
                Write-Action "将备份旧目录 $LinkPath -> $backupPath"
            } else {
                New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
                Write-Warning "路径 $LinkPath 已存在且不是目录联接，正在移出备份至 $backupPath..."
                try {
                    Move-Item -LiteralPath $LinkPath -Destination $backupPath -ErrorAction Stop
                } catch {
                    throw "无法备份旧目录 $LinkPath（可能正被占用），请关闭占用程序后重试: $($_.Exception.Message)"
                }
            }
        } else {
            throw "路径 $LinkPath 已存在且不是目录联接，请备份清理后重试。"
        }
    }
    New-JunctionSafe -LinkPath $LinkPath -TargetPath $TargetPath
}

function Test-SameFileContent {
    param(
        [Parameter(Mandatory)] [string]$PathA,
        [Parameter(Mandatory)] [string]$PathB
    )
    $bytesA = [System.IO.File]::ReadAllBytes($PathA)
    $bytesB = [System.IO.File]::ReadAllBytes($PathB)
    if ($bytesA.Length -ne $bytesB.Length) {
        return $false
    }
    for ($i = 0; $i -lt $bytesA.Length; $i++) {
        if ($bytesA[$i] -ne $bytesB[$i]) {
            return $false
        }
    }
    return $true
}

function Set-FileLink {
    param(
        [Parameter(Mandatory)] [string]$LinkPath,
        [Parameter(Mandatory)] [string]$TargetPath
    )
    if (-not (Test-Path -LiteralPath $TargetPath)) {
        throw "未找到源文件: $TargetPath"
    }
    $existing = Get-Item -LiteralPath $LinkPath -Force -ErrorAction SilentlyContinue
    if ($existing) {
        if ($existing.LinkType -eq "SymbolicLink" -and (Test-LinkToTarget -Item $existing -ExpectedTarget $TargetPath)) {
            return
        }
        if ($existing.LinkType -eq "HardLink" -and (Test-SameFileContent -PathA $LinkPath -PathB $TargetPath)) {
            return
        }
        if ([string]::IsNullOrEmpty($existing.LinkType)) {
            if (-not (Test-SameFileContent -PathA $LinkPath -PathB $TargetPath)) {
                $backupPath = "$LinkPath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
                if ($DryRun) {
                    Write-Action "将备份现有规则文件: $LinkPath -> $backupPath"
                } else {
                    Copy-Item -LiteralPath $LinkPath -Destination $backupPath -Force
                    Write-Host "已备份原文件至: $backupPath"
                }
            }
        }
        if ($DryRun) {
            Write-Action "将替换文件链接: $LinkPath -> $TargetPath"
            return
        }
        Remove-Item -LiteralPath $LinkPath -Force
    } elseif ($DryRun) {
        Write-Action "将建立文件链接: $LinkPath -> $TargetPath"
        return
    }

    $parentDir = Split-Path -Parent $LinkPath
    if (-not (Test-Path -LiteralPath $parentDir)) {
        New-Item -ItemType Directory -Force -Path $parentDir | Out-Null
    }
    try {
        New-Item -ItemType SymbolicLink -Path $LinkPath -Target $TargetPath -ErrorAction Stop | Out-Null
        Write-Action "已建立符号链接: $LinkPath -> $TargetPath"
    } catch {
        New-Item -ItemType HardLink -Path $LinkPath -Target $TargetPath -ErrorAction Stop | Out-Null
        Write-Action "已建立硬链接: $LinkPath <=> $TargetPath"
    }
}

function Ensure-JsonObjectProperty {
    param(
        [Parameter(Mandatory)] $Object,
        [Parameter(Mandatory)] [string]$Name,
        [Parameter(Mandatory)] $DefaultValue
    )
    $prop = $Object.PSObject.Properties[$Name]
    if (-not $prop -or $null -eq $prop.Value) {
        $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $DefaultValue -Force
    }
    return $Object.PSObject.Properties[$Name].Value
}

function Merge-UniqueStringList {
    param(
        [Parameter(Mandatory)] $Container,
        [Parameter(Mandatory)] [string]$PropertyName,
        [Parameter(Mandatory)] [string[]]$RequiredItems
    )
    $prop = $Container.PSObject.Properties[$PropertyName]
    $current = if ($prop -and $null -ne $prop.Value) { @($prop.Value | ForEach-Object { [string]$_ }) } else { @() }
    $merged = [System.Collections.Generic.List[string]]::new()
    foreach ($item in $current) {
        if ($merged -cnotcontains $item) {
            $merged.Add($item)
        }
    }
    $addedCount = 0
    foreach ($item in $RequiredItems) {
        if ($merged -cnotcontains $item) {
            $merged.Add($item)
            $addedCount++
        }
    }
    if ($addedCount -gt 0 -or -not $prop -or $null -eq $prop.Value) {
        $Container | Add-Member -NotePropertyName $PropertyName -NotePropertyValue ([string[]]$merged.ToArray()) -Force
    }
    return $addedCount
}

function Sync-AntigravityPermissions {
    param(
        [Parameter(Mandatory)] [string]$ConfigPath,
        [Parameter(Mandatory)] [string[]]$AllowRules,
        [Parameter(Mandatory)] [string[]]$AskRules,
        [Parameter(Mandatory)] [string[]]$DenyRules
    )
    $exists = Test-Path -LiteralPath $ConfigPath
    if ($exists) {
        $raw = [System.IO.File]::ReadAllText($ConfigPath, $Utf8NoBom)
        if ([string]::IsNullOrWhiteSpace($raw)) {
            $config = [PSCustomObject]@{}
        } else {
            $config = $raw | ConvertFrom-Json -ErrorAction Stop
        }
    } else {
        $config = [PSCustomObject]@{}
    }

    $userSettings = Ensure-JsonObjectProperty -Object $config -Name "userSettings" -DefaultValue ([PSCustomObject]@{})
    $grants = Ensure-JsonObjectProperty -Object $userSettings -Name "globalPermissionGrants" -DefaultValue ([PSCustomObject]@{})

    $addedAllow = Merge-UniqueStringList -Container $grants -PropertyName "allow" -RequiredItems $AllowRules
    $addedAsk = Merge-UniqueStringList -Container $grants -PropertyName "ask" -RequiredItems $AskRules
    $addedDeny = Merge-UniqueStringList -Container $grants -PropertyName "deny" -RequiredItems $DenyRules
    $totalAdded = $addedAllow + $addedAsk + $addedDeny

    if ($exists -and $totalAdded -eq 0) {
        Write-Host "Antigravity allow/ask/deny 规则已是最新，无需修改 config.json。"
        return
    }

    if ($DryRun) {
        Write-Action "将写入 Antigravity 权限规则至 $ConfigPath（新增 allow: $addedAllow 条，ask: $addedAsk 条，deny: $addedDeny 条）"
        return
    }

    $configDir = Split-Path -Parent $ConfigPath
    if (-not (Test-Path -LiteralPath $configDir)) {
        New-Item -ItemType Directory -Force -Path $configDir | Out-Null
    }

    if ($exists) {
        $backupPath = "$ConfigPath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item -LiteralPath $ConfigPath -Destination $backupPath -Force
        Write-Host "已备份原配置至: $backupPath"
    }

    $jsonOut = $config | ConvertTo-Json -Depth 20
    [System.IO.File]::WriteAllText($ConfigPath, $jsonOut, $Utf8NoBom)
    Write-Host "已写入 Antigravity 权限规则（新增 allow: $addedAllow 条，ask: $addedAsk 条，deny: $addedDeny 条）。"
    Write-Warning "若 Antigravity 正在运行，请先重启应用以加载最新权限规则，并避免运行时写回覆盖。"
}

function Sync-AntigravityExtras {
    $geminiConfigDir = Expand-UserPath "~/.gemini/config"
    $legacyGlobalSkills = Join-Path $geminiConfigDir "skills"
    $legacyItem = Get-Item -LiteralPath $legacyGlobalSkills -Force -ErrorAction SilentlyContinue
    if ($legacyItem) {
        if (Test-LinkToTarget -Item $legacyItem -ExpectedTarget $RepoRoot) {
            Remove-JunctionSafe -LinkPath $legacyGlobalSkills -Reason "移除重复旧全局联接"
        } else {
            Write-Warning "检测到 $legacyGlobalSkills 已存在，若包含同名技能可能导致 Antigravity 重复加载，请按需清理。"
        }
    }

    $legacyUserSkillsPlugin = Join-Path $geminiConfigDir "plugins\user-skills"
    if (Test-Path -LiteralPath $legacyUserSkillsPlugin) {
        if ($DryRun) {
            Write-Action "将移除重复旧技能插件目录: $legacyUserSkillsPlugin"
        } else {
            Remove-Item -LiteralPath $legacyUserSkillsPlugin -Recurse -Force
            Write-Action "已移除重复旧技能插件目录: $legacyUserSkillsPlugin"
        }
    }

    $fastIoDir = Expand-UserPath "~/.agents/agy-fast-io"
    $fastIoPluginLink = Join-Path $geminiConfigDir "plugins\fast-io"
    $pluginBackupDir = Join-Path $geminiConfigDir "plugins-backup"

    if (-not (Test-Path -LiteralPath $fastIoDir)) {
        if ($DryRun) {
            Write-Action "将克隆 agy-fast-io 到 $fastIoDir"
        } else {
            if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
                throw "未检测到 git，无法克隆 agy-fast-io。"
            }
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $fastIoDir) | Out-Null
            Invoke-Native { git clone "$FastIoRepoUrl" "$fastIoDir" } "agy-fast-io git clone 失败"
        }
    }

    $fastIoPluginSrc = Join-Path $fastIoDir "plugin"
    $fastIoRulesTarget = Join-Path $fastIoPluginSrc "rules"
    $fastIoRulesLink = Join-Path $fastIoPluginLink "rules"

    if (Test-Path -LiteralPath $fastIoPluginSrc) {
        $existingFastIo = Get-Item -LiteralPath $fastIoPluginLink -Force -ErrorAction SilentlyContinue
        if ($existingFastIo) {
            if ($existingFastIo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
                Remove-JunctionSafe -LinkPath $fastIoPluginLink -Reason "重建 fast-io 真实插件目录"
            } else {
                $existingRules = Get-Item -LiteralPath $fastIoRulesLink -Force -ErrorAction SilentlyContinue
                if (-not ($existingRules -and (Test-LinkToTarget -Item $existingRules -ExpectedTarget $fastIoRulesTarget))) {
                    $backupPath = Join-Path $pluginBackupDir "fast-io.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
                    if ($DryRun) {
                        Write-Action "将备份旧插件目录: $fastIoPluginLink -> $backupPath"
                    } else {
                        New-Item -ItemType Directory -Force -Path $pluginBackupDir | Out-Null
                        Write-Warning "路径 $fastIoPluginLink 已存在且非脚本接管目录，正在移出备份至 $backupPath..."
                        try {
                            Move-Item -LiteralPath $fastIoPluginLink -Destination $backupPath -ErrorAction Stop
                        } catch {
                            throw "无法备份旧插件目录 $fastIoPluginLink（可能正被占用），请关闭占用程序后重试: $($_.Exception.Message)"
                        }
                    }
                }
            }
        }

        if (-not (Test-Path -LiteralPath $fastIoPluginLink)) {
            if ($DryRun) {
                Write-Action "将创建 fast-io 插件目录: $fastIoPluginLink"
            } else {
                New-Item -ItemType Directory -Force -Path $fastIoPluginLink | Out-Null
            }
        }

        $fastIoPluginJsonSrc = Join-Path $fastIoPluginSrc "plugin.json"
        if (Test-Path -LiteralPath $fastIoPluginJsonSrc) {
            Set-FileLink -LinkPath (Join-Path $fastIoPluginLink "plugin.json") -TargetPath $fastIoPluginJsonSrc
        }
        $fastIoReadmeSrc = Join-Path $fastIoPluginSrc "README.md"
        if (Test-Path -LiteralPath $fastIoReadmeSrc) {
            Set-FileLink -LinkPath (Join-Path $fastIoPluginLink "README.md") -TargetPath $fastIoReadmeSrc
        }
        if (Test-Path -LiteralPath $fastIoRulesTarget) {
            Set-DirectoryJunction -LinkPath $fastIoRulesLink -TargetPath $fastIoRulesTarget -BackupRoot $pluginBackupDir
        }
    }

    $antigravityConfigPath = Join-Path $geminiConfigDir "config.json"
    $allowRules = @(
        "command(rg)",
        "command(git status)",
        "command(git diff)",
        "command(git log)",
        "command(git show)",
        "command(git blame)",
        "command(git ls-files)",
        "command(git grep)",
        "command(git rev-parse)",
        "command(ls)",
        "command(dir)",
        "command(pwd)",
        "command(Get-ChildItem)",
        "command(Get-Location)",
        "command(Get-Command)",
        "command(Measure-Object)",
        "command(where.exe)",
        "command(tree)"
    )
    $askRules = @(
        "command(curl)",
        "command(Invoke-WebRequest)",
        "command(iwr)",
        "command(wget)",
        "command(Invoke-RestMethod)",
        "command(irm)",
        "command(del)",
        "command(Remove-Item)",
        "command(rm)",
        "command(ri)",
        "command(rmdir)",
        "command(rd)",
        "command(erase)",
        "command(Clear-Content)"
    )
    $denyRules = @(
        "command(rg --pre)",
        "command(git clean)",
        "command(format)",
        "command(git reset --hard)",
        "command(git checkout .)",
        "command(git stash)",
        "command(git commit --no-verify)",
        "command(git push --force)",
        "command(git push -f)",
        "read_file($(Join-Path $HOME '.dsh'))"
    )
    Sync-AntigravityPermissions -ConfigPath $antigravityConfigPath -AllowRules $allowRules -AskRules $askRules -DenyRules $denyRules
}

function Install-AndroidCli {
    param(
        [Parameter(Mandatory)] [string]$CliPath
    )
    if ($DryRun) {
        Write-Action "将为当前用户安装 Google Android CLI 到 $CliPath"
        return
    }

    $url = "https://dl.google.com/android/cli/latest/windows_x86_64/install.cmd"
    $installer = Join-Path ([System.IO.Path]::GetTempPath()) "android-cli-$([guid]::NewGuid()).cmd"
    try {
        Write-Action "正在为当前用户安装 Google Android CLI..."
        Invoke-Native { curl.exe -fsSL $url -o $installer } "下载 Android CLI 安装脚本失败，请检查网络后重新同步"
        Invoke-Native { & $installer } "Android CLI 安装失败，请检查安装输出后重新同步"
    } finally {
        Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue
    }
    if (-not (Test-Path -LiteralPath $CliPath -PathType Leaf)) {
        throw "安装后未找到 $CliPath，请检查 Android CLI 安装目录和用户 PATH 后重新同步。"
    }
    Invoke-Native { & $CliPath --version } "Android CLI 初始化失败，请运行 android --version 检查安装"
}

function Remove-DuplicateGeminiAndroidCliSkill {
    $geminiSkillsDir = Expand-UserPath "~/.gemini/config/skills"
    $dupDir = Join-Path $geminiSkillsDir "android-cli"
    if (Test-Path -LiteralPath $dupDir) {
        if ($DryRun) {
            Write-Action "将移除重复的 Gemini 局部技能副本（Antigravity 已直接读取 ~/.agents/skills）: $dupDir"
        } else {
            Remove-Item -LiteralPath $dupDir -Recurse -Force
            Write-Action "已移除重复的 Gemini 局部技能副本: $dupDir"
        }
    }
    if ((-not $DryRun) -and (Test-Path -LiteralPath $geminiSkillsDir -PathType Container)) {
        $remaining = @(Get-ChildItem -LiteralPath $geminiSkillsDir -Force -ErrorAction SilentlyContinue)
        if ($remaining.Count -eq 0) {
            Remove-Item -LiteralPath $geminiSkillsDir -Force
            Write-Action "已移除空的目录: $geminiSkillsDir"
        }
    }
}

function Sync-AndroidCli {
    $cli = (Get-Command android.exe -CommandType Application -ErrorAction SilentlyContinue).Path
    if (-not $cli) {
        $cli = Expand-UserPath "~/AppData/AndroidCLI/android.exe"
        if (-not (Test-Path -LiteralPath $cli -PathType Leaf)) {
            Install-AndroidCli -CliPath $cli
        }
    }

    $skill = Expand-UserPath "~/.agents/skills/android-cli/SKILL.md"
    if (Test-Path -LiteralPath $skill -PathType Leaf) {
        Remove-DuplicateGeminiAndroidCliSkill
        return
    }
    if ($DryRun) {
        Write-Action "将执行 android init，为检测到的 Agent 安装 android-cli 技能"
        Remove-DuplicateGeminiAndroidCliSkill
        return
    }
    Invoke-Native { & $cli init } "未能安装 android-cli 技能，请根据上方 android init 的错误信息处理后重新同步"
    if (-not (Test-Path -LiteralPath $skill -PathType Leaf)) {
        throw "android init 执行后未找到 $skill，请检查 Android CLI 输出的技能安装目录。"
    }
    Remove-DuplicateGeminiAndroidCliSkill
}

function Resolve-OpenCodeCli {
    $cmd = Get-Command opencode -ErrorAction SilentlyContinue
    if ($cmd) {
        return $cmd.Source
    }
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $desktopCli = Join-Path $env:LOCALAPPDATA "Programs\ai.opencode.desktop\resources\opencode-cli.exe"
        if (Test-Path -LiteralPath $desktopCli -PathType Leaf) {
            return $desktopCli
        }
    }
    return $null
}

function Sync-OpenCodeExtras {
    param(
        [Parameter(Mandatory)] [string]$ProxyUrl
    )
    if ([string]::IsNullOrWhiteSpace($ProxyUrl)) {
        Write-Host "跳过 OpenCode 代理配置：未指定代理地址。" -ForegroundColor DarkGray
        return
    }

    $cli = Resolve-OpenCodeCli
    if (-not $cli) {
        Write-Host "跳过 OpenCode 代理配置：未检测到 opencode CLI。" -ForegroundColor DarkGray
        return
    }

    $global:LASTEXITCODE = 0
    $rawEnv = (& $cli service get env) -join "`n"
    if ($LASTEXITCODE -ne 0) {
        throw "读取 OpenCode 后台服务环境变量失败 (退出码: $LASTEXITCODE)"
    }

    $currentEnv = if ([string]::IsNullOrWhiteSpace($rawEnv)) {
        [PSCustomObject]@{}
    } else {
        $rawEnv | ConvertFrom-Json -ErrorAction Stop
    }

    $httpProp = $currentEnv.PSObject.Properties["HTTP_PROXY"]
    $httpsProp = $currentEnv.PSObject.Properties["HTTPS_PROXY"]
    $needHttp = (-not $httpProp) -or ([string]$httpProp.Value -ne $ProxyUrl)
    $needHttps = (-not $httpsProp) -or ([string]$httpsProp.Value -ne $ProxyUrl)

    if (-not $needHttp -and -not $needHttps) {
        Write-Host "OpenCode 后台服务代理已是最新 ($ProxyUrl)，无需修改。"
        return
    }

    if ($DryRun) {
        Write-Action "将为 OpenCode 后台服务设置 HTTP_PROXY / HTTPS_PROXY = $ProxyUrl 并启动服务"
        return
    }

    if ($needHttp) {
        Invoke-Native { & $cli service set env HTTP_PROXY $ProxyUrl } "设置 OpenCode HTTP_PROXY 失败"
    }
    if ($needHttps) {
        Invoke-Native { & $cli service set env HTTPS_PROXY $ProxyUrl } "设置 OpenCode HTTPS_PROXY 失败"
    }
    Invoke-Native { & $cli service start } "启动 OpenCode 后台服务失败"
    Write-Action "已为 OpenCode 后台服务配置代理: $ProxyUrl"
}

if (-not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
    throw "未找到配置文件: $ConfigFile"
}

$manifest = [System.IO.File]::ReadAllText($ConfigFile, $Utf8NoBom) | ConvertFrom-Json -ErrorAction Stop
$allTargets = @($manifest.targets)

if ($Target -and $Target.Count -gt 0) {
    $requestedTargets = @(
        $Target |
            ForEach-Object { $_ -split ',' } |
            ForEach-Object { $_.Trim() } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )
    $knownNames = @($allTargets | ForEach-Object { $_.name })
    foreach ($req in $requestedTargets) {
        if ($knownNames -notcontains $req) {
            throw "未知目标名称: $req（可用目标: $($knownNames -join ', ')）"
        }
    }
    $selectedTargets = @($allTargets | Where-Object { $requestedTargets -contains $_.name })
} else {
    $selectedTargets = $allTargets
}

$antigravitySelected = [bool]($selectedTargets | Where-Object { $_.name -ieq "antigravity" })
$opencodeSelected = [bool]($selectedTargets | Where-Object { $_.name -ieq "opencode" })

if ($Pull) {
    if ($DryRun) {
        Write-Action "将执行 git pull --ff-only: $RepoRoot"
        $fastIoDir = Expand-UserPath "~/.agents/agy-fast-io"
        if ($antigravitySelected -and (Test-Path -LiteralPath (Join-Path $fastIoDir ".git"))) {
            Write-Action "将执行 git pull --ff-only: $fastIoDir"
        }
    } else {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
            throw "未检测到 git，请先安装 Git 后重试。"
        }
        Write-Host "==> 拉取最新 skills 仓库..." -ForegroundColor Cyan
        Invoke-Native { git -C "$RepoRoot" pull --ff-only } "skills git pull 失败"
        $fastIoDir = Expand-UserPath "~/.agents/agy-fast-io"
        if ($antigravitySelected -and (Test-Path -LiteralPath (Join-Path $fastIoDir ".git"))) {
            Write-Host "==> 拉取最新 agy-fast-io 仓库..." -ForegroundColor Cyan
            Invoke-Native { git -C "$fastIoDir" pull --ff-only } "agy-fast-io git pull 失败"
        }
    }
}

foreach ($t in $selectedTargets) {
    $detectDir = Expand-UserPath $t.detect
    if (-not (Test-Path -LiteralPath $detectDir) -and ($t.name -ine "antigravity")) {
        Write-Host "跳过目标 $($t.name)：未检测到 $detectDir" -ForegroundColor DarkGray
        continue
    }

    Write-Host "==> 同步目标: $($t.name) (rules-only)" -ForegroundColor Cyan

    if ($t.PSObject.Properties["rules"] -and $null -ne $t.rules) {
        $ruleSrcRaw = [string]$t.rules.src
        $ruleSrc = if ($ruleSrcRaw -match '^~' -or [System.IO.Path]::IsPathRooted($ruleSrcRaw)) {
            Expand-UserPath $ruleSrcRaw
        } else {
            [System.IO.Path]::GetFullPath((Join-Path $RepoRoot $ruleSrcRaw))
        }
        $ruleDest = Expand-UserPath $t.rules.dest
        switch ($t.rules.mode) {
            "link" {
                Set-FileLink -LinkPath $ruleDest -TargetPath $ruleSrc
            }
            default {
                throw "目标 $($t.name) 配置了不支持的规则模式: $($t.rules.mode)"
            }
        }
    }
}

$geminiConfigDir = Expand-UserPath "~/.gemini/config"
if ($antigravitySelected -and ((Test-Path -LiteralPath $geminiConfigDir) -or $DryRun)) {
    Write-Host "==> 同步 Antigravity 专属扩展与权限规则..." -ForegroundColor Cyan
    Sync-AntigravityExtras
}

$opencodeConfigDir = Expand-UserPath "~/.config/opencode"
if ($opencodeSelected -and ((Test-Path -LiteralPath $opencodeConfigDir) -or (Resolve-OpenCodeCli) -or $DryRun)) {
    Write-Host "==> 同步 OpenCode 后台服务代理配置..." -ForegroundColor Cyan
    Sync-OpenCodeExtras -ProxyUrl $OpenCodeProxy
}

if (-not $Target) {
    Sync-AndroidCli
}

Write-Host "同步完成。" -ForegroundColor Green
