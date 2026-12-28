param([switch]$Check)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$relative = 'data/wall.json'
$file = Join-Path $root $relative
$start = [datetime]::new(2027,1,1)
function Get-WallToday {
    [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([datetime]::UtcNow,'China Standard Time').Date
}
function Invoke-WallGit {
    $output = & git.exe -C $root @args
    if ($LASTEXITCODE -ne 0) { throw "Git 操作失败（$($args[0])）。请检查网络、GitHub 登录和分支状态。没有强制推送。" }
    $output
}
function Read-Wall {
    $data = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($data.entries -isnot [array]) { throw '记录文件格式异常，已停止以保护已有内容。' }
    $data
}
function Test-WallRepo {
    if ((Invoke-WallGit branch --show-current) -ne 'main') { throw '请先切回 main 分支。' }
    foreach ($remote in @((Invoke-WallGit remote get-url origin)) + @(Invoke-WallGit remote get-url --push --all origin)) {
        if ($remote -notmatch '^https://github\.com/b0xwood/boxwood-blog(\.git)?/?$') { throw '仓库地址与博客不符。' }
    }
    if (Invoke-WallGit status --porcelain --untracked-files=no -- $relative) {
        throw '记录文件有未提交的改动，已保留原文件，请先核对。'
    }
    $base = Invoke-WallGit merge-base HEAD origin/main
    if ($base -ne (Invoke-WallGit rev-parse origin/main)) { throw '本地与远端分支不同步，请先核对。' }
    $pending = @(Invoke-WallGit rev-list origin/main..HEAD)
    foreach ($id in $pending) {
        $names = @(Invoke-WallGit diff-tree --no-commit-id --name-only -r $id)
        if ($names.Count -ne 1 -or $names[0] -ne $relative -or
            (Invoke-WallGit log -1 --format=%s $id) -notmatch '^diary: update \d{4}-\d{2}-\d{2}$') {
            throw '本地还有其他提交未推送。为避免一并公开，已停止上传。'
        }
    }
    $pending.Count
}
function Send-Wall {
    $null = Test-WallRepo
    $id = Invoke-WallGit rev-parse HEAD
    Invoke-WallGit push --quiet origin "$($id):refs/heads/main"
    if ((Invoke-WallGit rev-parse origin/main) -ne $id) { throw '暂未确认 GitHub 同步，请稍后重试。' }
}
function Save-WallItem([datetime]$Date,[string]$Kind,[string]$Title,[string]$Review) {
    if ($Date.Date -lt $start -or $Date.Date -gt (Get-WallToday)) { throw '只能记录 2027 年元旦至今天的作品。' }
    $Title = $Title.Trim()
    $Review = $Review.Trim()
    if (!$Title -or $Title.Length -gt 150 -or $Review.Length -gt 500 -or $Kind -notin 'movie','horror','book') {
        throw '请检查类型、片名或书名（最多 150 字）和短评（最多 500 字）。'
    }
    if ((Test-WallRepo) -gt 0) { throw '上次记录还没有上传，请先点「重试上传」。' }
    $data = Read-Wall
    $key = $Date.ToString('yyyy-MM-dd')
    $same = @($data.entries | Where-Object {
        $_.date -eq $key -and $_.title -eq $Title -and (($_.type -eq 'book') -eq ($Kind -eq 'book'))
    })
    if ($same.Count -gt 0) {
        if ($same[0].review -ceq $Review -and $same[0].type -eq $Kind) { return }
        if ([Windows.Forms.MessageBox]::Show("当天已有《$Title》，要更新类型和短评吗？",'格子墙','YesNo') -ne 'Yes') { return }
        $same[0].review = $Review
        $same[0].type = $Kind
    } else {
        $data.entries += [pscustomobject][ordered]@{date=$key;type=$Kind;title=$Title;review=$Review}
    }
    $json = ConvertTo-Json -InputObject $data -Depth 6
    if (($json | ConvertFrom-Json).entries.Count -ne $data.entries.Count) { throw '记录校验未通过，已停止写入。' }
    $tmp = Join-Path $root ('.git\wall-' + [guid]::NewGuid() + '.tmp')
    [IO.File]::WriteAllText($tmp, $json + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
    $previous = Join-Path $root '.git\wall-previous.json'
    [IO.File]::Replace($tmp, $file, $previous)
    try {
        Invoke-WallGit commit --quiet --only -m "diary: update $key" -- $relative
    } catch {
        [IO.File]::Copy($previous,$file,$true)
        throw
    }
    try { Send-Wall } catch { throw "本地已保存。稍后点「重试上传」。$($_.Exception.Message)" }
    return $true
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$form = [Windows.Forms.Form]::new()
$form.Text = '格子墙  ·  Boxwood'
$form.StartPosition = 'CenterScreen'
$form.AutoScaleMode = 'Dpi'
$form.AutoScaleDimensions = [Drawing.SizeF]::new(96,96)
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.ClientSize = [Drawing.Size]::new(484,516)
$form.BackColor = 'White'
$form.ForeColor = [Drawing.ColorTranslator]::FromHtml('#24445A')
$form.Font = [Drawing.Font]::new('Microsoft YaHei UI',10)
function New-WallControl($Class,$Text,$X,$Y,$Width,$Height) {
    $c = New-Object "System.Windows.Forms.$Class"
    $c.Text = $Text
    $c.SetBounds($X,$Y,$Width,$Height)
    $form.Controls.Add($c)
    return $c
}
$heading = New-WallControl Label '格子墙' 26 22 200 40
$heading.Font = [Drawing.Font]::new('SimSun',19,[Drawing.FontStyle]::Bold)
$when = New-WallControl DateTimePicker '' 270 24 184 32
$today = Get-WallToday
$when.Format = 'Custom'
$when.CustomFormat = 'yyyy 年 MM 月 dd 日'
$when.MinDate = $start
$when.MaxDate = if ($today -lt $start) { $start } else { $today }
$when.Value = $when.MaxDate
$movie = New-WallControl RadioButton '电影' 30 78 110 28
$horror = New-WallControl RadioButton '恐怖片' 176 78 115 28
$book = New-WallControl RadioButton '书籍' 328 78 115 28
$movie.Checked = $true
$null = New-WallControl Label '片名或书名' 26 122 425 24
$titleBox = New-WallControl TextBox '' 30 149 424 30
$titleBox.MaxLength = 150
$null = New-WallControl Label '短评  ·  选填，最多 500 字' 26 192 430 24
$reviewBox = New-WallControl TextBox '' 30 220 424 108
$reviewBox.Multiline = $true
$reviewBox.ScrollBars = 'Vertical'
$reviewBox.MaxLength = 500
$consent = New-WallControl CheckBox '已看完 / 读完，允许公开标题和短评' 30 344 425 28
$save = New-WallControl Button '保存并发布' 30 391 228 42
$save.FlatStyle = 'Flat'
$save.ForeColor = 'White'
$save.BackColor = [Drawing.ColorTranslator]::FromHtml('#087CA5')
$retry = New-WallControl Button '重试上传' 277 391 177 42
$retry.FlatStyle = 'Flat'
$status = New-WallControl Label '每次记一部电影或一本书，可补记往日。' 26 452 435 56
$status.ForeColor = [Drawing.ColorTranslator]::FromHtml('#506C7D')
if ($today -lt $start) {
    $status.Text = '从 2027 年 1 月 1 日起开放记录。现在可以预览这个窗口。'
    $save.Enabled = $false
    $retry.Enabled = $false
}
function Set-WallBusy([bool]$Busy) {
    $save.Enabled = !$Busy
    $retry.Enabled = !$Busy
    $form.UseWaitCursor = $Busy
    if ($Busy) { $status.Text = '正在同步到 GitHub…' }
    $form.Refresh()
}
$save.Add_Click({
    if (!$consent.Checked) { $status.Text = '发布前请先勾选公开确认。'; return }
    $kind = if ($book.Checked) { 'book' } elseif ($horror.Checked) { 'horror' } else { 'movie' }
    try {
        Set-WallBusy $true
        if (Save-WallItem $when.Value $kind $titleBox.Text $reviewBox.Text) {
            $status.Text = '已推送至 GitHub，等待博客自动部署。可以继续记下一条。'
            $titleBox.Clear()
            $reviewBox.Clear()
            $consent.Checked = $false
        } else { $status.Text = '没有新增或更改记录。' }
    } catch { $status.Text = $_.Exception.Message }
    finally { Set-WallBusy $false }
})
$retry.Add_Click({
    try {
        Set-WallBusy $true
        if ((Test-WallRepo) -gt 0) {
            Send-Wall
            $status.Text = '上次保存的记录已推送。等待博客自动部署。'
        } else { $status.Text = '没有待上传的记录。' }
    } catch { $status.Text = $_.Exception.Message }
    finally { Set-WallBusy $false }
})
if ($Check) {
    $null = Read-Wall
    "Form OK. Publish enabled = $($save.Enabled). Start = $($when.MinDate.ToString('yyyy-MM-dd'))"
} else {
    [void]$form.ShowDialog()
}
$form.Dispose()
