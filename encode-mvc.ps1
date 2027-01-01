<#
.SYNOPSIS
  Encode a 3D video (SBS/TAB) to Blu-ray 3D (H.264 MVC) using x264-mvc, ffmpeg and tsMuxeR.

.DESCRIPTION
  The 3D layout is read from the input file name (the names of Oku3D and NTM-3D/mpv-android). '_', '-', '.' and
  space mean the same:
    Half SBS: sbs, 3d, hsbs, h_sbs, half_sbs, sbs_half, half_2x1
    Full SBS: fsbs, full_sbs, sbs_full, 2x1, full_2x1
    Half TAB: tab, tb, ou, overunder, over_under, topbottom, top_bottom, htab, htb, hou, h_tab, h_tb, h_ou,
              half_tab, half_tb, half_ou, half_overunder, half_1x2, tab_half, tb_half
    Full TAB: ftab, ftb, fou, full_tab, full_tb, full_ou, full_overunder, full_1x2, 1x2, tab_full, tb_full
    Eyes    : lr, rl -> which eye is first; rl is put in the usual order. At the end of a name without a layout: half SBS
  Any aspect ratio is supported: each eye is scaled to fit the Blu-ray eye frame (1920x1080 or
  1280x720) with the correct display aspect ratio and padded with black bars.

.PARAMETER Format
  Override the file name detection: fsbs, hsbs, ftab, htab (also sbs, tb, htb, ftb, frames).
.PARAMETER SwapEyes
  The input has the right eye first (left or top half, or first picture): exchange the eyes, so that the output has the
  usual order. Set by itself when the file name says rl; -SwapEyes:$false keeps the order of the input.
.PARAMETER InputFile
  The 3D video file: side by side, top/bottom or frame by frame.
.PARAMETER OutDir
  Folder for the result (default: that of the input).
.PARAMETER EyeHeight
  Lines per eye: 1080 (default) or 720.
.PARAMETER Fps
  Output frame rate, such as 24000/1001, 50 or 60000/1001. auto (default) picks one the 3D format has.
.PARAMETER IgnoreSar
  Ignore the pixel aspect the source states, for files that state a wrong one.
.PARAMETER Output
  iso (default, needs tsMuxeR) or mvc (raw Annex B MVC stream).
.PARAMETER Name
  Output file name without extension (default: the input name).
.PARAMETER Target
  disc (default): everything together stays within 48 Mb/s, the read rate of an ordinary 3D disc.
  max: the most the Blu-ray 3D format allows, 48 Mb/s per eye and 64 Mb/s together (video 60 Mb/s, no deblocking).
  Sets -MaxBitrate, -BufSize and -DiscRate; each of them can still be given.
.PARAMETER Crf
  Picture quality: lower is better and larger. Without it, and without -TargetBitrate or -DiscSize, the video gets the
  best quality the limits of the target allow: two passes at 98 % of the peak.
.PARAMETER Preset
  How hard the encoder works, as in x264: medium, slower, veryslow ... Slower gives a smaller file at the same quality.
  Default: that of the encoder's Blu-ray 3D preset, slower.
.PARAMETER DiscSize
  Make the ISO fit a disc and use its room for the picture: BD25, BD50, or a size in GB (1 GB = 1000000000 bytes).
  Sound and subtitles are prepared and measured first; the video gets the rest, less a margin of 7 %, in two passes.
.PARAMETER TargetBitrate
  Average of both eyes in kb/s instead of a quality.
.PARAMETER TwoPass
  Encode twice, to spread the bits of -TargetBitrate better.
.PARAMETER MaxBitrate
  Video peak of both eyes in kb/s; any value you give is used as is. Default: what sound and subtitles leave of the
  read rate, at most 48000, or 60000 with -Target max.
.PARAMETER BufSize
  Buffer of both eyes in kbit (default 20000).
.PARAMETER Split
  How the eyes share the peak: auto (each gets what its content needs), even, or a fixed percentage for the base view.
.PARAMETER DiscRate
  Read rate in kb/s for everything together: both eyes, audio and overhead (default 48000, or 64000 with -Target max).
.PARAMETER HighFps
  What to do with a source of more than 24 fps, as Blu-ray 3D has 1920x1080 at 23.976 fps only:
    720p   1280x720 at 59.94 or 50 fps, keeps every picture
    drop   1920x1080, leaves pictures out: sharp, but motion is less even
    blend  1920x1080, averages the pictures: even motion, but moving things are softer
  Without it the script asks, unless -EyeHeight 720, -Fps or -NoLimits already answers the question.
.PARAMETER SubDepth
  Depth of the subtitles, from -127 to 127: positive is in front of the screen, negative behind it, in pixels per eye;
  0 leaves them on the screen. Without it the script asks when the source has any. Text and image subtitles (PGS) of the
  shape of the disc picture are used, images of another size are scaled; those that cannot work on a disc are left out,
  and the script names them. Side-by-side image subtitles whose depth changes keep their own depth.
.PARAMETER ChapterMinutes
  The disc gets the chapters of the source. If it has none: one every this many minutes (default 5), 0 for none.
.PARAMETER NoLimits
  For players or files that are not bound to the Blu-ray 3D format: no peak, buffer, level or mux rate limit
  (unless you set -MaxBitrate), and the source frame rate is kept unless -Fps is given.
.PARAMETER X264
  Use this x264.exe instead of the one found or downloaded.
.PARAMETER FfmpegDir
  Folder with ffmpeg.exe and ffprobe.exe to use.
.PARAMETER TsMuxer
  Use this tsMuxeR.exe instead of the one downloaded.
.PARAMETER KeepTemp
  Keep the temporary files.
.PARAMETER X264Args
  Extra x264 options, added last so that they override everything the script sets.
#>
param(
    [Parameter(Position = 0)]
    [string]$InputFile,

    [string]$Format = '',
    [switch]$SwapEyes,
    [ValidateSet('iso', 'mvc')][string]$Output = 'iso',
    [string]$OutDir = '',
    [string]$Name = '',
    [ValidateRange(64, 4320)][int]$EyeHeight = 1080,
    [string]$Fps = 'auto',
    [ValidateSet('ask', '720p', 'drop', 'blend')][string]$HighFps = 'ask',
    [double]$Crf = -1,
    [ValidateSet('disc', 'max')][string]$Target = 'disc',
    [int]$MaxBitrate = 0,
    [int]$BufSize = 0,
    [int]$TargetBitrate = 0,
    [string]$DiscSize = '',
    [string]$Split = 'auto',
    [int]$DiscRate = 0,
    [string]$Preset = '',
    [Nullable[int]]$SubDepth = $null,
    [ValidateRange(0, 1440)][int]$ChapterMinutes = 5,
    [string]$X264 = '',
    [string]$FfmpegDir = '',
    [string]$TsMuxer = '',
    [string]$X264Args = '',
    [switch]$NoLimits,
    [switch]$TwoPass,
    [switch]$IgnoreSar,
    [switch]$KeepTemp
)

$ErrorActionPreference = 'Stop'
if ($null -ne $SubDepth -and [math]::Abs($SubDepth) -gt 127) { throw '-SubDepth goes from -127 to 127.' }

if (-not $InputFile) {
    Write-Host 'Usage: .\encode-mvc.ps1 <input> [-Format fsbs|hsbs|ftab|htab] [-SwapEyes] [-Output iso|mvc] [-OutDir dir]'
    Write-Host '                        [-EyeHeight 1080|720] [-Fps auto|24000/1001|50|60000/1001|...] [-HighFps 720p|drop|blend] [-Crf n] [-Target disc|max] [-MaxBitrate kbps] [-BufSize kbit] [-TargetBitrate kbps] [-DiscSize BD25|BD50|GB] [-Split auto|even|1-99] [-DiscRate kbps] [-Preset name] [-SubDepth -127..127] [-ChapterMinutes n] [-Name file]'
    Write-Host '                        [-X264 path] [-FfmpegDir dir] [-TsMuxer path] [-TwoPass] [-NoLimits] [-X264Args "..."] [-IgnoreSar] [-KeepTemp]'
    Write-Host 'The 3D format is detected from the file name (e.g. movie.fsbs.mkv, movie_HTAB_RL.mp4) unless -Format is given.'
    exit
}

# Limits of the two targets (BDA white paper 2.B, July 2011, chapter 6 and Annex A.4). In 'disc' the total is what
# one clip may have there; 'max' uses the higher total for both clips.
$limits = if ($Target -eq 'max') { @{ Video = 60000; Most = 60000; Buffer = 20000; Rate = 64000 } } else { @{ Video = 40000; Most = 48000; Buffer = 20000; Rate = 48000 } }
$userPeak = $MaxBitrate -gt 0
if (-not $userPeak) { $MaxBitrate = $limits.Video }
if ($BufSize -le 0) { $BufSize = $limits.Buffer }
if ($DiscRate -le 0) { $DiscRate = $limits.Rate }
$discBytes = 0
if ($DiscSize) {
    $gb = 0.0
    if ($DiscSize -eq 'BD25') { $discBytes = 25025314816 }
    elseif ($DiscSize -eq 'BD50') { $discBytes = 50050629632 }
    elseif ([double]::TryParse($DiscSize, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$gb) -and $gb -gt 0) { $discBytes = [long]($gb * 1e9) }
    else { throw "-DiscSize is BD25, BD50 or a size in GB, not '$DiscSize'." }
    if ($TargetBitrate -gt 0 -or $Crf -ge 0) { throw '-DiscSize works out the bitrate itself; leave out -Crf and -TargetBitrate.' }
    if ($Output -ne 'iso') { throw '-DiscSize needs -Output iso.' }
    $TwoPass = $true
}
if ($TwoPass -and $TargetBitrate -le 0 -and -not $DiscSize) { throw '-TwoPass needs -TargetBitrate.' }

$root = $PSScriptRoot
if (-not $root) { $root = (Get-Location).Path }

function Resolve-Format([string]$text) {
    # '_' stands for any separator.
    $has = { param($p) $text -match "(?<![a-z0-9])($($p -replace '_', '[-_. ]'))(?![a-z0-9])" }
    if (& $has 'hsbs|h_sbs|half_sbs|sbs_half|half_2x1') { return @{ Layout = 'sbs'; Full = $false } }
    elseif (& $has 'h_?(tab|tb|ou)|half_(tab|tb|ou|1x2|overunder)|(tab|tb|ou)_half') { return @{ Layout = 'tb'; Full = $false } }
    elseif (& $has 'fsbs|full_sbs|sbs_full|2x1') { return @{ Layout = 'sbs'; Full = $true } }
    elseif (& $has 'f(tab|tb|ou)|full_(tab|tb|ou|overunder)|(tab|tb|ou)_full|1x2') { return @{ Layout = 'tb'; Full = $true } }
    elseif (& $has 'tab|tb|ou|overunder|over_under|topbottom|top_bottom') { return @{ Layout = 'tb'; Full = $false } }
    elseif (& $has 'sbs|3d') { return @{ Layout = 'sbs'; Full = $false } }
    elseif ($text -match '[-_. ](lr|rl)$') { return @{ Layout = 'sbs'; Full = $false } }
    return $null
}

function Find-Tool([string]$name, [string[]]$dirs) {
    foreach ($d in $dirs) {
        if ($d) {
            $p = Join-Path $d $name
            if (Test-Path -LiteralPath $p) { return (Resolve-Path -LiteralPath $p).ProviderPath }
        }
    }
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function ConvertTo-Rational([string]$s) {
    if ($s -match '^(\d+(?:\.\d+)?)[/:](\d+(?:\.\d+)?)$') {
        $d = [double]$matches[2]
        if ($d -eq 0) { return 0.0 }
        return [double]$matches[1] / $d
    }
    $v = 0.0
    if ([double]::TryParse($s, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    return 0.0
}

function Get-Even([double]$v) { [int]([math]::Max(2, 2 * [math]::Round($v / 2))) }

$inputFull = (Resolve-Path -LiteralPath $InputFile).ProviderPath
$baseName = [System.IO.Path]::GetFileNameWithoutExtension($inputFull)
$outName = if ($Name) { $Name } else { $baseName }

# Format: -Format override, otherwise taken from the file name.
$layout = $null
if ($Format) {
    $f = $Format.ToLower()
    $f = switch ($f) {
        'sbs' { 'fsbs' } 'fullsbs' { 'fsbs' } 'halfsbs' { 'hsbs' }
        'tb' { 'ftab' } 'ftb' { 'ftab' } 'fulltb' { 'ftab' } 'fulltab' { 'ftab' }
        'htb' { 'htab' } 'halftb' { 'htab' } 'halftab' { 'htab' }
        default { $f }
    }
    if ($f -eq 'frames') { $layout = @{ Layout = 'frames'; Full = $true } }
    elseif ($f -in @('fsbs', 'hsbs', 'ftab', 'htab')) { $layout = Resolve-Format $f }
    else { throw "Invalid -Format '$Format'. Use fsbs, hsbs, ftab, htab or frames." }
}
else {
    $layout = Resolve-Format $baseName
    if (-not $layout) { throw "Could not detect the 3D format from '$baseName'. Add a marker such as fsbs/hsbs/ftab/htab to the file name or pass -Format." }
}

function Get-ReleaseTool([string]$repo, [string]$assetPattern, [string]$destName, [string]$tag = '') {
    $destDir = Join-Path $root 'downloaded-tools'
    if ($tag) { $destDir = Join-Path $destDir ([IO.Path]::GetFileNameWithoutExtension($destName) + "-$tag") }
    $dest = Join-Path $destDir $destName
    if (Test-Path -LiteralPath $dest) { return $dest }
    Write-Host "Downloading $destName from github.com/$repo ..."
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/$(if ($tag) { "releases/tags/$tag" } else { 'releases/latest' })" -Headers @{ 'User-Agent' = 'encode-mvc' }
    $asset = $rel.assets | Where-Object { $_.name -match $assetPattern -and $_.name -notmatch '\.(sha256|sha512|md5)$' } | Select-Object -First 1
    if (-not $asset) { throw "No release asset matching '$assetPattern' in $repo." }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("dl_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $zip = Join-Path $tmp $asset.name
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -UseBasicParsing
        $expected = $null
        $sumAsset = $rel.assets | Where-Object { $_.name -eq ($asset.name + '.sha256') } | Select-Object -First 1
        if ($sumAsset) {
            $text = (Invoke-WebRequest -Uri $sumAsset.browser_download_url -UseBasicParsing).Content
            if ($text -is [byte[]]) { $text = [Text.Encoding]::UTF8.GetString($text) }
            $expected = $text.Trim().Split()[0]
        }
        else {
            $sums = $rel.assets | Where-Object { $_.name -match '^checksums?\.sha256$' } | Select-Object -First 1
            if ($sums) {
                $text = (Invoke-WebRequest -Uri $sums.browser_download_url -UseBasicParsing).Content
                if ($text -is [byte[]]) { $text = [Text.Encoding]::UTF8.GetString($text) }
                $m = [regex]::Match($text, '(?m)^([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($asset.name) + '\s*$')
                if ($m.Success) { $expected = $m.Groups[1].Value }
            }
        }
        if (-not $expected) { throw "No checksum published for $($asset.name); refusing to use it." }
        if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $expected.ToUpper()) { throw "Checksum mismatch for $($asset.name)." }
        $extract = Join-Path $tmp 'x'
        Expand-Archive -LiteralPath $zip -DestinationPath $extract
        $dir = Split-Path -Parent $dest
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $exe = Get-ChildItem -LiteralPath $extract -Recurse -Filter $destName | Select-Object -First 1
        if (-not $exe) { throw "$destName not found inside $($asset.name)." }
        # Keep the whole folder: tsMuxeR needs the DLLs next to it, ffmpeg tools come in a bin folder.
        Copy-Item -Path (Join-Path $exe.DirectoryName '*') -Destination $dir -Recurse -Force
        return $dest
    }
    finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

# Tools: use what is given or found locally, otherwise download release builds (checksum-verified).
$x264 = if ($X264) { $X264 } else { Find-Tool 'x264.exe' @($root, (Join-Path $root 'downloaded-tools')) }
function Test-Runs([string]$exe) {
    if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { return $false }
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & $exe --version *> $null; return ($LASTEXITCODE -eq 0) } catch { return $false } finally { $ErrorActionPreference = $prev }
}
if (-not $X264 -and $x264 -and -not (Test-Runs $x264)) {
    Write-Warning "'$x264' does not start (missing DLLs?); using the release build instead."
    $x264 = $null
}
if (-not $x264) { $x264 = Get-ReleaseTool 'NTM-3D/x264-mvc' 'windows-x64\.zip$' 'x264.exe' }
if (-not (Test-Runs $x264)) { throw "x264.exe at '$x264' does not start." }
if (-not (Test-Path -LiteralPath $x264)) { throw "x264.exe not found at '$x264'." }
$ffDirs = @($FfmpegDir, $root, (Join-Path $root 'downloaded-tools'))
$ffmpeg = Find-Tool 'ffmpeg.exe' $ffDirs
$ffprobe = Find-Tool 'ffprobe.exe' $ffDirs
if (-not $ffmpeg -or -not $ffprobe) {
    $ffmpeg = Get-ReleaseTool 'BtbN/FFmpeg-Builds' '^ffmpeg-master-latest-win64-gpl\.zip$' 'ffmpeg.exe'
    $ffprobe = Join-Path (Split-Path -Parent $ffmpeg) 'ffprobe.exe'
}
if ($Output -eq 'iso') {
    # tsMuxeR 4.0.0 built with tools/tsmuxer-3d.patch. It writes the clock references of a 3D disc close enough together
    # for any split of the read rate, and builds full films, where the tsMuxeR releases can stop with "Reading buffer
    # overflow" or put a slice into the wrong view.
    $clockMuxer = Join-Path $root 'downloaded-tools\tsMuxeR-3d\tsMuxeR.exe'
    $tsmuxer = if ($TsMuxer) { $TsMuxer }
    elseif (Test-Path -LiteralPath $clockMuxer) { $clockMuxer }
    else { Get-ReleaseTool 'NTM-3D/x264-mvc' '^tsMuxeR-3d-win64\.zip$' 'tsMuxeR.exe' 'v2.1.0' }
    if (-not (Test-Path -LiteralPath $tsmuxer)) { throw "tsMuxeR.exe not found at '$tsmuxer'." }
}

# Probe the source
$probe = & $ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,width,height,sample_aspect_ratio,avg_frame_rate,r_frame_rate,pix_fmt,color_range,color_space,color_transfer,color_primaries -of json "$inputFull" | ConvertFrom-Json
$vs = $probe.streams | Select-Object -First 1
if (-not $vs -or -not $vs.width -or -not $vs.height) { throw 'No video stream found in input.' }
$srcW = [int]$vs.width
$srcH = [int]$vs.height
if (-not $PSBoundParameters.ContainsKey('SwapEyes')) { $SwapEyes = $baseName -match '(?<![a-z0-9])rl(?![a-z0-9])' }
if ($SwapEyes) { Write-Host 'Eyes  : right eye first in the input, exchanged for the output' }
$sar = 1.0
if (-not $IgnoreSar -and $vs.sample_aspect_ratio -and $vs.sample_aspect_ratio -match '^(\d+):(\d+)$' -and [int]$matches[1] -gt 0 -and [int]$matches[2] -gt 0) {
    $sar = [double]$matches[1] / [double]$matches[2]
}
# On full-size stacked video, 1:2 (top/bottom) or 2:1 (side by side) only describes the stacking, not the pixels.
if ($layout.Full -and (($layout.Layout -eq 'tb' -and $sar -eq 0.5) -or ($layout.Layout -eq 'sbs' -and $sar -eq 2))) {
    Write-Host "Ignoring the $($vs.sample_aspect_ratio) pixel aspect flag: it describes the full-size 3D stacking."
    $sar = 1.0
}
$srcFps = ConvertTo-Rational $vs.avg_frame_rate
if ($srcFps -le 0) { $srcFps = ConvertTo-Rational $vs.r_frame_rate }
$duration = 0.0
$durText = & $ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$inputFull"
if ($durText) { [void][double]::TryParse(($durText | Select-Object -First 1), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$duration) }

# Output frame rate. Blu-ray 3D has 1920x1080 at 24000/1001 and 1280x720 at 50 or 60000/1001 only;
# exactly 24 fps is a 2D format (BDA white paper 2.B, July 2011, 6.2).
$fpsMap = @{
    '24000/1001' = @{ Val = 24000 / 1001; Mux = '23.976' }
    '24'         = @{ Val = 24; Mux = '24' }
    '50'         = @{ Val = 50; Mux = '50' }
    '60000/1001' = @{ Val = 60000 / 1001; Mux = '59.94' }
}
# Frame-sequential input interleaves both eyes, so the per-eye rate is half the stream rate.
if ($layout.Layout -eq 'frames') { $srcFps = $srcFps / 2 }
$fpsKey = $Fps.Trim()
# More than 24 fps does not fit 1920x1080 in 3D: the user decides what gives way.
$fixedHeight = $PSBoundParameters.ContainsKey('EyeHeight')
if ($HighFps -eq '720p' -and $fixedHeight -and $EyeHeight -ne 720) { throw "-HighFps 720p and -EyeHeight $EyeHeight contradict each other." }
if ($HighFps -eq 'ask' -and $srcFps -gt 24.5 -and $EyeHeight -ne 720 -and $fpsKey -eq 'auto' -and -not $NoLimits) {
    $choices = @(if (-not $fixedHeight) { '720p' }) + 'drop', 'blend'
    $about = @{
        '720p'  = '1280x720, keeps every picture'
        'drop'  = '1920x1080 at 23.976 fps, leaves pictures out: sharp, but motion is less even'
        'blend' = '1920x1080 at 23.976 fps, averages the pictures: even motion, but moving things are softer'
    }
    if ([Console]::IsInputRedirected) { throw "The source has $($srcFps.ToString('0.##')) fps, and Blu-ray 3D has 1920x1080 at 23.976 fps only. Choose with -HighFps $($choices -join ', ')." }
    Write-Host "The source has $($srcFps.ToString('0.##')) fps. Blu-ray 3D has 1920x1080 at 23.976 fps only. What should be done?"
    for ($i = 0; $i -lt $choices.Count; $i++) { Write-Host "  $($i + 1). $($choices[$i].PadRight(5))  $($about[$choices[$i]])" }
    while ($HighFps -eq 'ask') {
        $answer = "$(Read-Host "Choose 1-$($choices.Count) (-HighFps skips this question)")".Trim()
        if ($answer -match '^[1-9]$' -and [int]$answer -le $choices.Count) { $HighFps = $choices[[int]$answer - 1] }
        elseif ($answer -in $choices) { $HighFps = $answer }
    }
}
if ($HighFps -eq '720p' -and $srcFps -gt 24.5) { $EyeHeight = 720 }
if ($fpsKey -eq 'auto') {
    if ($NoLimits) { $fpsKey = if ($layout.Layout -ne 'frames' -and $vs.avg_frame_rate -match '^[1-9]') { $vs.avg_frame_rate -replace '/1$', '' } else { $srcFps.ToString('0.######', [Globalization.CultureInfo]::InvariantCulture) } }
    elseif ($EyeHeight -eq 720) { $fpsKey = if ([math]::Abs($srcFps - 25) -lt 0.05 -or [math]::Abs($srcFps - 50) -lt 0.05) { '50' } else { '60000/1001' } }
    else { $fpsKey = '24000/1001' }
}
elseif ($fpsKey -eq '23.976') { $fpsKey = '24000/1001' }
elseif ($fpsKey -eq '59.94') { $fpsKey = '60000/1001' }
if (-not $fpsMap.ContainsKey($fpsKey)) {
    $fpsVal = ConvertTo-Rational $fpsKey
    if ($fpsVal -le 0) { throw "Cannot read -Fps '$Fps'. Use auto, a number or a fraction such as 24000/1001." }
    $fpsMap[$fpsKey] = @{ Val = $fpsVal; Mux = $fpsVal.ToString('0.###', [Globalization.CultureInfo]::InvariantCulture) }
}
$fpsOk = if ($EyeHeight -eq 720) { @('50', '60000/1001') } else { @('24000/1001') }
if (-not $NoLimits -and $fpsKey -notin $fpsOk) { Write-Warning "$fpsKey fps at $EyeHeight lines is outside the Blu-ray 3D format ($($fpsOk -join ' or ')); players may show no picture." }
# 24 -> 24000/1001 and 60 -> 60000/1001: play every picture 0.1 % slower instead of dropping one in a thousand.
$slow = [math]::Abs($srcFps / $fpsMap[$fpsKey].Val - 1.001) -lt 0.0002
$fpsX264 = $fpsKey
$fewer = $srcFps / $fpsMap[$fpsKey].Val -gt 1.002
# Leaving out or blending pictures of a frame-sequential source would mix up the eyes: put them side by side first.
$pairEyes = $fewer -and $layout.Layout -eq 'frames'
# Frame-sequential input carries two pictures per output frame.
if ($layout.Layout -eq 'frames' -and -not $pairEyes) { $n, $d = $fpsKey -split '/'; $fpsX264 = (2 * [double]$n).ToString([Globalization.CultureInfo]::InvariantCulture) + $(if ($d) { "/$d" }) }
$fpsMux = $fpsMap[$fpsKey].Mux
$keyint = [int][math]::Round($fpsMap[$fpsKey].Val)

# Geometry: per-eye canvas is fixed by the Blu-ray profile; the eye picture is fitted into it keeping its display aspect ratio.
$canvasH = $EyeHeight
$canvasW = 2 * [int][math]::Round($EyeHeight * 16 / 9 / 2)
if (-not $NoLimits -and $EyeHeight -notin 720, 1080) { Write-Warning "$EyeHeight lines per eye is outside the Blu-ray 3D format (1080 or 720)." }

# Subtitles: the disc draws them flat and moves them by the depth of a 3D plane, which the encoder writes.
$subs = @()
$scaled = @()  # image tracks of the shape of the disc picture, but of another size
$paired = @()  # image tracks with every line drawn side by side, once for each eye
if ($Output -eq 'iso') {
    $subProbe = & $ffprobe -v error -select_streams s -show_entries stream=index,codec_name:stream_tags=title,language -of json "$inputFull" | ConvertFrom-Json
    $subStreams = @($subProbe.streams | Where-Object { $_ })
    # An image track tells its size in each picture only; look at a few minutes of the film.
    $pgsSize = @{}
    $pgsPair = @{}
    $pgsStreams = @($subStreams | Where-Object { $_.codec_name -eq 'hdmv_pgs_subtitle' } | ForEach-Object { [int]$_.index })
    if ($pgsStreams) {
        Add-Type -Path (Join-Path $root 'tools\PgsScaler.cs') -IgnoreWarnings
        $look = Join-Path ([System.IO.Path]::GetTempPath()) ("mvc_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $look | Out-Null
        $prevEap = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            foreach ($place in @(0, 0.1, 0.3, 0.5, 0.7 | ForEach-Object { [int]($duration * $_) } | Select-Object -Unique)) {
                $lookArgs = @($pgsStreams | ForEach-Object { '-map', "0:$_", '-c', 'copy', '-t', '60', (Join-Path $look "${_}_$place.sup") })
                & $ffmpeg -v fatal -y -ss $place -i $inputFull @lookArgs 2>&1 | Out-Null
            }
            $ErrorActionPreference = $prevEap
            foreach ($index in $pgsStreams) {
                $seen = [PgsScaler]::Look([string[]]@(Get-ChildItem -LiteralPath $look -Filter "${index}_*.sup" | ForEach-Object { $_.FullName }))
                if ($seen[0]) { $pgsSize[$index] = "$($seen[0])x$($seen[1])" }
                $pgsPair[$index] = $seen[2] -eq 1
            }
        }
        finally {
            $ErrorActionPreference = $prevEap
            Remove-Item -LiteralPath $look -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    foreach ($t in $subStreams) {
        $label = "$($t.index + 1)$(if ($t.tags.language) { " $($t.tags.language)" })$(if ($t.tags.title) { " '$($t.tags.title)'" })"
        $size = if ($pgsSize[[int]$t.index]) { $pgsSize[[int]$t.index] -split 'x' }
        # Each half of a side-by-side track is a whole picture, squeezed to half the width or not.
        $pair = $pgsPair[[int]$t.index] -and (([int]$size[0] * $canvasH -eq [int]$size[1] * $canvasW) -or ([int]$size[0] * $canvasH -eq 2 * [int]$size[1] * $canvasW))
        $why = if ($t.codec_name -notin 'subrip', 'ass', 'ssa', 'mov_text', 'webvtt', 'text', 'hdmv_pgs_subtitle') { "a disc cannot hold $($t.codec_name)" }
        elseif ($pair -and $subs.Count -lt 32) { '' }
        elseif ($t.tags.title -match '(?<![a-z0-9])3D(?![a-z0-9])') { 'made for 3D files, it would show twice on a disc' }
        elseif ($size -and [int]$size[0] * $canvasH -ne [int]$size[1] * $canvasW) { "images for $($size -join 'x'), another shape than the ${canvasW}x$canvasH of the disc" }
        elseif ($subs.Count -eq 32) { 'a disc has room for 32' }
        if ($why) { Write-Warning "Subtitle track $label left out: $why."; continue }
        $subs += [int]$t.index
        if ($pair) {
            $paired += [int]$t.index
            Write-Host "Subtitle track $label is side by side and becomes one line for both eyes."
        }
        elseif ($size -and [int]$size[1] -ne $canvasH) {
            $scaled += [int]$t.index
            Write-Host "Subtitle track $label is scaled from $($size -join 'x') to ${canvasW}x$canvasH."
        }
    }
}
if ($subs -and $null -eq $SubDepth) {
    if ([Console]::IsInputRedirected) { throw 'The source has subtitles. Choose their depth with -SubDepth, from -127 to 127 (0: on the screen).' }
    Write-Host "The disc gets $($subs.Count) subtitle track(s). How far in front of the screen should they be?"
    while ($null -eq $SubDepth) {
        $answer = "$(Read-Host 'Depth: 1 to 127 in front, -1 to -127 behind, 0 on the screen (-SubDepth skips this question)')".Trim()
        if ($answer -match '^[+-]?\d{1,3}$' -and [math]::Abs([int]$answer) -le 127) { $SubDepth = [int]$answer }
    }
}
$subPlane = $subs -and $SubDepth -ne 0
if ($subs) { Write-Host "Subs  : $($subs.Count) track(s) at depth $SubDepth" }

switch ($layout.Layout) {
    'sbs' {
        $eyeW = [int][math]::Floor($srcW / 2); $eyeH = $srcH
        $dar = if ($layout.Full) { $eyeW * $sar / $eyeH } else { 2 * $eyeW * $sar / $eyeH }
    }
    'tb' {
        $eyeW = $srcW; $eyeH = [int][math]::Floor($srcH / 2)
        $dar = if ($layout.Full) { $eyeW * $sar / $eyeH } else { $eyeW * $sar / (2 * $eyeH) }
    }
    'frames' {
        $eyeW = $srcW; $eyeH = $srcH
        $dar = $srcW * $sar / $srcH
    }
}
if ($dar -ge $canvasW / $canvasH) { $fitW = $canvasW; $fitH = [math]::Min($canvasH, (Get-Even ($canvasW / $dar))) }
else { $fitH = $canvasH; $fitW = [math]::Min($canvasW, (Get-Even ($canvasH * $dar))) }
# Color: a disc has BT.709 in the limited range (16-235). Raw pictures carry no labels, so convert here and label below.
if ($vs.color_transfer -in 'smpte2084', 'arib-std-b67' -or $vs.color_primaries -eq 'bt2020' -or $vs.color_space -match '^bt2020') {
    throw "The source is HDR or BT.2020 video ($((@($vs.color_space, $vs.color_primaries, $vs.color_transfer) | Where-Object { $_ }) -join ", ")). Blu-ray 3D has BT.709 only; convert the source to it first."
}
$color = 'out_range=tv:out_color_matrix=bt709'
if ($vs.pix_fmt -notmatch '^(gbr|rgb|bgr|argb|abgr|0rgb|0bgr|pal8)') {
    $inRange = if ($vs.color_range -eq 'pc' -or $vs.pix_fmt -match '^yuvj') { 'pc' } else { 'tv' }
    # Without a label: standard definition is BT.601, the rest BT.709.
    $inMatrix = if ($vs.color_space -in 'bt709', 'fcc', 'smpte170m', 'bt470bg', 'smpte240m') { $vs.color_space } elseif ($eyeH -le 576 -and $eyeW -le 1024) { 'smpte170m' } else { 'bt709' }
    $color += ":in_range=${inRange}:in_color_matrix=$inMatrix"
    if ($inRange -eq 'pc' -or $inMatrix -ne 'bt709') { Write-Host "Color : converted from $(if ($inRange -eq 'pc') { 'full' } else { 'limited' }) range $inMatrix to limited range bt709" }
}
$fitFilter = "scale=${fitW}:${fitH}:${color}:flags=lanczos+accurate_rnd+full_chroma_int,setsar=1,pad=${canvasW}:${canvasH}:(ow-iw)/2:(oh-ih)/2:black"
# Blending: five steps per output picture, so that each one is the average of the source over exactly its own time.
$blend = if ($HighFps -eq 'blend' -and $fewer) { "fps=5*$fpsKey,tmix=frames=5,trim=start_frame=4,framestep=5,setpts=PTS-4/(5*$fpsKey)/TB," } else { '' }
$tail = "$(if ($slow) { 'settb=AVTB,setpts=PTS*1001/1000,' })${blend}fps=$fpsX264,format=yuv420p"

switch ($layout.Layout) {
    'sbs' {
        $res = "$($canvasW * 2)x$canvasH"
        $vf = "-filter_complex `"[0:v]crop=iw/2:ih:0:0,$fitFilter[l];[0:v]crop=iw/2:ih:iw/2:0,$fitFilter[r];[l][r]hstack,$tail`""
    }
    'tb' {
        $res = "${canvasW}x$($canvasH * 2)"
        $vf = "-filter_complex `"[0:v]crop=iw:ih/2:0:0,$fitFilter[t];[0:v]crop=iw:ih/2:0:ih/2,$fitFilter[b];[t][b]vstack,$tail`""
    }
    'frames' {
        $res = "$($canvasW * $(if ($pairEyes) { 2 } else { 1 }))x$canvasH"
        $vf = "-vf `"$fitFilter,$(if ($pairEyes) { 'stereo3d=al:sbsl,' })$tail`""
        if ($pairEyes) { $layout.Layout = 'sbs' }
    }
}
Write-Host ("Input : {0}x{1} (SAR {2:N3}), {3:N3} fps" -f $srcW, $srcH, $sar, $srcFps)
Write-Host ("Format: {0}{1}, eye DAR {2:N3} -> fitted {3}x{4} in {5}x{6}, packed {7}, {8} fps" -f $(if ($layout.Full) { 'full ' } else { 'half ' }), $layout.Layout, $dar, $fitW, $fitH, $canvasW, $canvasH, $res, $fpsX264)

$presetArgs = "$(if ($Target -eq 'max') { '--mvc-bluray3d-max' } else { '--mvc-bluray3d' }) --keyint $keyint"
# Without limits there is no Blu-ray 3D preset, so its speed and quality are given here.
if ($NoLimits) { $presetArgs = "--preset slower --crf 14 --mvc --aud --slices 4 --bframes 3 --ref 4 --keyint $keyint" }

if (-not $OutDir) { $OutDir = Split-Path -Parent $inputFull }
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }
$OutDir = (Resolve-Path -LiteralPath $OutDir).ProviderPath

$temp = Join-Path ([System.IO.Path]::GetTempPath()) ("mvc_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp | Out-Null
$failed = $false
$ownPlanes = @{}  # 3D plane -> first picture and depth of each line, in turn

function Format-Bat([string]$s) { $s -replace '%', '%%' }

try {
    $mvcTemp = Join-Path $temp 'stereo.mvc'
    $bat = Join-Path $temp 'encode.bat'
    $pathDirs = (@((Split-Path -Parent $ffmpeg), (Split-Path -Parent $x264)) | Select-Object -Unique) -join ';'
    # Sound and subtitles come first: what is wrong with them shows before the long encode, and their size is known.
    if ($Output -eq 'iso') {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $trackOutput = & $tsmuxer $inputFull 2>&1 | ForEach-Object { "$_" }
        $ErrorActionPreference = $prevEap
        $tracks = @()
        $current = $null
        foreach ($line in $trackOutput) {
            if ($line -match 'Track ID:\s*(\d+)') { $current = [ordered]@{ Id = $matches[1]; Type = ''; Codec = ''; Lang = ''; Delay = 0 }; continue }
            if ($line -match 'Stream type:\s*(.+)') { if ($current) { $current.Type = $matches[1].Trim() }; continue }
            if ($line -match 'Stream ID:\s*(.+)') { if ($current) { $current.Codec = $matches[1].Trim(); $tracks += [pscustomobject]$current; $current = $null }; continue }
        }

        # Language and delay come after the stream ID, which completes a track.
        $id = ''
        foreach ($line in $trackOutput) {
            if ($line -match 'Track ID:\s*(\d+)') { $id = $matches[1] }
            elseif ($line -match 'Stream lang:\s*([a-z]{3})' -and $matches[1] -ne 'und') { $language = $matches[1]; $tracks | Where-Object { $_.Id -eq $id } | ForEach-Object { $_.Lang = $language } }
            elseif ($line -match 'Stream delay:\s*(-?\d+)') { $delay = [int]$matches[1]; $tracks | Where-Object { $_.Id -eq $id } | ForEach-Object { $_.Delay = $delay } }
        }

        $inputFwd = $inputFull -replace '\\', '/'
        $mvcFwd = $mvcTemp -replace '\\', '/'
        $metaPath = Join-Path $temp 'remux.meta'
        $metaLines = @('MUXOPT --blu-ray')  # completed below, with the read rate
        # tsMuxeR numbers a combined AVC/MVC track's MVC part 1 and its AVC part 2.
        $metaLines += "V_MPEG4/ISO/AVC, $mvcFwd, subTrack=2, fps=$fpsMux"
        $metaLines += "V_MPEG4/ISO/MVC, $mvcFwd, subTrack=1, fps=$fpsMux"
        # Audio codecs a Blu-ray player accepts; anything else is converted to AC-3 at its maximum bitrate.
        $audioFilter = "aresample=48000,$(if ($slow) { 'asetrate=47952,' })aresample=48000:async=1:first_pts=0"
        $bdAudio = 'A_AC3|A_EAC3|A_DTS|A_LPCM'
        # Everything that has to be converted, read from the source in one go for each kind.
        # Text subtitles go to tsMuxeR as files: only there it draws lines that overlap in time together. Out of an MKV it
        # writes the second one after the first has ended, up to seconds late.
        $retime = @($tracks | Where-Object { ([int]$_.Id - 1) -in $subs -and $_.Codec -match '^S_' -and ($slow -or $_.Codec -match '^S_TEXT' -or ([int]$_.Id - 1) -in ($scaled + $paired)) })
        $convert = @($tracks | Where-Object { $_.Codec -match '^A_' -and ($slow -or ($_.Codec -notmatch "^($bdAudio)" -and -not ($_.Codec -eq 'A_MLP' -and $_.Type -eq 'TRUE-HD'))) })
        $subArgs = @($retime | ForEach-Object {
            $index = [int]$_.Id - 1
            $codec = ($subStreams | Where-Object { [int]$_.index -eq $index }).codec_name
            if ($index -in ($scaled + $paired)) { '-map', "0:$index", '-c', 'copy', (Join-Path $temp "images_$($_.Id).sup") }
            elseif ($_.Codec -notmatch '^S_TEXT') { '-map', "0:$index", '-c', 'copy', (Join-Path $temp "subs_$($_.Id).mkv") }
            else { '-map', "0:$index", '-c:s', $(if ($codec -eq 'subrip') { 'copy' } else { 'srt' }), (Join-Path $temp "subs_$($_.Id).srt") }
        })
        $audioArgs = @($convert | ForEach-Object { '-map', "0:$([int]$_.Id - 1)", '-af', $audioFilter, '-c:a', 'ac3', '-b:a', '640k', '-ac', '6', (Join-Path $temp "audio_$($_.Id).ac3") })
        $ErrorActionPreference = 'Continue'
        $stretch = @(if ($slow) { '-itsscale', '1.001' })
        if ($retime) { & $ffmpeg -v error -y @stretch -i $inputFull @subArgs 2>&1 | Out-Host }
        if ($convert) { & $ffmpeg -v error -y -i $inputFull @audioArgs 2>&1 | Out-Host }
        $ErrorActionPreference = $prevEap
        foreach ($t in $tracks) {
            if ($t.Type -eq 'H.264') { continue }
            if ($t.Codec -match '^V_') { continue }
            $lang = if ($t.Lang) { ", lang=$($t.Lang)" } else { '' }
            if ($t.Codec -match '^S_') {
                if (([int]$t.Id - 1) -notin $subs) { continue }
                # tsMuxeR draws text as pictures and needs the picture size for that. Its own letters are tiny and touch the edge.
                if ($t.Codec -match '^S_TEXT') { $lang += ", video-width=$canvasW, video-height=$canvasH, fps=$fpsMux, font-name=Arial, font-size=$([int]($canvasH / 20)), font-border=3, bottom-offset=$([int]($canvasH / 22))" }
                if ($subPlane -and ([int]$t.Id - 1) -notin $paired) { $lang += ', 3d-plane=0' }
            }
            if ($t.Codec -match '^S_TEXT') {
                $srt = Join-Path $temp "subs_$($t.Id).srt"
                $text = if (Test-Path -LiteralPath $srt) { [System.IO.File]::ReadAllText($srt) } else { '' }
                if (-not $text.Trim()) { Write-Warning "Subtitle track $($t.Id) is empty and left out."; continue }
                # The styles of ASS and others are not drawn. The mark at the start tells tsMuxeR that the text is UTF-8.
                if (($subStreams | Where-Object { [int]$_.index -eq [int]$t.Id - 1 }).codec_name -ne 'subrip') { $text = $text -replace '</?font[^>]*>', '' }
                [System.IO.File]::WriteAllText($srt, $text, (New-Object System.Text.UTF8Encoding($true)))
                $metaLines += "S_TEXT/UTF8, $($srt -replace '\\', '/')$lang"
                continue
            }
            if (([int]$t.Id - 1) -in ($scaled + $paired)) {
                $images = Join-Path $temp "images_$($t.Id).sup"
                $sup = Join-Path $temp "subs_$($t.Id).sup"
                # The number of the frame rate in H.264 on a disc.
                $rateCode = switch ([math]::Round($fpsMap[$fpsKey].Val, 2)) { 23.98 { 1 } 24 { 2 } 25 { 3 } 29.97 { 4 } 50 { 6 } 59.94 { 7 } default { 8 } }
                try {
                    if (([int]$t.Id - 1) -in $scaled) { [void][PgsScaler]::Run($images, $sup, $canvasW, $canvasH, $rateCode) }
                    else { $lineDepths = [PgsScaler]::Join($images, $sup, $canvasW, $canvasH, $rateCode, $fpsMap[$fpsKey].Val) }
                }
                catch { $failed = $true; throw "Converting subtitle track $($t.Id) failed: $($_.Exception.Message). Files kept in $temp" }
                if (([int]$t.Id - 1) -in $paired) {
                    $range = @(for ($i = 1; $i -lt $lineDepths.Count; $i += 2) { $lineDepths[$i] }) | Measure-Object -Minimum -Maximum
                    # A difference of one pixel is rounding. Plane 0 is for the depth of -SubDepth, the others for one track each.
                    if ($range.Count -and $range.Maximum - $range.Minimum -gt 1 -and $ownPlanes.Count -lt 31) {
                        $plane = $ownPlanes.Count + 1
                        $ownPlanes[$plane] = $lineDepths
                        $lang += ", 3d-plane=$plane"
                        Write-Host "Subtitle track $($t.Id) keeps its own depth, $($range.Minimum) to $($range.Maximum), on 3D plane $plane"
                    }
                    else {
                        if ($subPlane) { $lang += ', 3d-plane=0' }
                        Write-Host "Subtitle track $($t.Id) has one depth and gets that of -SubDepth"
                    }
                }
                $metaLines += "$($t.Codec), $($sup -replace '\\', '/')$lang"
                continue
            }
            if ($t.Codec -match '^S_' -and $slow) {
                # Copied with its times stretched like the picture.
                $stretched = Join-Path $temp "subs_$($t.Id).mkv"
                if (-not (Test-Path -LiteralPath $stretched) -or (Get-Item -LiteralPath $stretched).Length -eq 0) { $failed = $true; throw "Subtitle conversion failed for track $($t.Id). Files kept in $temp" }
                $metaLines += "$($t.Codec), $($stretched -replace '\\', '/'), track=1$lang"
                continue
            }
            # tsMuxeR calls TrueHD A_MLP when the AC-3 part that a disc needs is missing, and A_AC3 when it is there.
            if ($t.Codec -eq 'A_MLP' -and $t.Type -eq 'TRUE-HD' -and -not $slow) {
                $thd = Join-Path $temp "audio_$($t.Id).thd"
                $core = Join-Path $temp "core_$($t.Id).ac3"
                $joined = Join-Path $temp "audio_$($t.Id).ac3"
                $map = "0:$([int]$t.Id - 1)"
                $ErrorActionPreference = 'Continue'
                & $ffmpeg -v fatal -y -i $inputFull -map $map -c copy -f truehd $thd -map $map -af aresample=48000 -c:a ac3 -b:a 640k -ac 6 $core 2>&1 | Out-Host
                $ffmpegExit = $LASTEXITCODE
                $ErrorActionPreference = $prevEap
                if ($ffmpegExit -ne 0) { $failed = $true; throw "Audio conversion failed for track $($t.Id). Files kept in $temp" }
                try { Add-Type -Path (Join-Path $root 'tools\TrueHdCore.cs') -IgnoreWarnings; [void][TrueHdCore]::Join($thd, $core, $joined) } catch { $failed = $true; throw }
                Remove-Item -LiteralPath $thd, $core
                Write-Host "Added the AC-3 part that a disc needs to TrueHD audio track $($t.Id)"
                $metaLines += "A_AC3, $($joined -replace '\\', '/')$(if ($t.Delay) { ", timeshift=$($t.Delay)ms" })$lang"
                continue
            }
            if ($t.Codec -match '^A_' -and ($slow -or $t.Codec -notmatch "^($bdAudio)")) {
                $ac3 = Join-Path $temp "audio_$($t.Id).ac3"
                if (-not (Test-Path -LiteralPath $ac3) -or (Get-Item -LiteralPath $ac3).Length -eq 0) { $failed = $true; throw "Audio conversion failed for track $($t.Id). Files kept in $temp" }
                Write-Host "Converted audio track $($t.Id) ($($t.Codec)) to AC-3$(if ($slow) { ', 0.1 % slower to match the picture' })"
                $metaLines += "A_AC3, $($ac3 -replace '\\', '/')$lang"
                continue
            }
            $metaLines += "$($t.Codec), $inputFwd, track=$($t.Id)$lang"
        }
        # The preset writes every message itself; tsMuxeR would only replace them with other values.
        if ($NoLimits -and -not $subPlane -and -not $ownPlanes.Count) { foreach ($i in 1, 2) { $metaLines[$i] += ', insertSEI' } }
    }

    # Each depth starts on the first picture of its line and stays until the next line, as on commercial discs: a player may
    # show a line a little longer than its time.
    if ($ownPlanes.Count) {
        $frames = [int][math]::Ceiling(($duration * 1.001 + 60) * $fpsMap[$fpsKey].Val)
        $details = foreach ($plane in $ownPlanes.Keys | Sort-Object) {
            $d = $ownPlanes[$plane]
            $from = 0
            $parts = for ($i = 0; $i -lt $d.Count; $i += 2) {
                $to = if ($i + 2 -lt $d.Count) { $d[$i + 2] - 1 } else { $frames - 1 }
                if ($to -ge $from) { "{`"start_frame`":$from,`"end_frame`":$to,`"depth`":$($d[$i + 1])}"; $from = $to + 1 }
            }
            "`"$plane`":{`"plane_id`":$plane,`"frame_rate`":$rateCode,`"num_frames`":$frames,`"segments`":[$($parts -join ',')]}"
        }
        $planeFile = Join-Path $temp 'planes.json'
        [System.IO.File]::WriteAllText($planeFile, "{`"format`":`"3dplaneforge-planes`",`"version`":1,`"frame_rate`":$rateCode,`"num_frames`":$frames,`"planes_details`":{$($details -join ',')}}", (New-Object System.Text.UTF8Encoding($false)))
    }

    if ($Output -eq 'iso') {
        $chapterProbe = & $ffprobe -v error -show_entries chapter=start_time -of json "$inputFull" | ConvertFrom-Json
        $stretched = if ($slow) { 1.001 } else { 1 }
        $chapters = @($chapterProbe.chapters | Where-Object { $_ } | ForEach-Object { [double]::Parse($_.start_time, [Globalization.CultureInfo]::InvariantCulture) * $stretched } | Where-Object { $_ -gt 0 -and $_ -lt $duration * $stretched - 1 })
        $own = $chapters.Count -gt 0
        if (-not $own -and $ChapterMinutes) { $chapters = @(for ($at = 60 * $ChapterMinutes; $at -lt $duration - 1; $at += 60 * $ChapterMinutes) { $at }) }
        if ($chapters) {
            $metaLines[0] += " --custom-chapters=" + ((@(0) + $chapters | ForEach-Object { [TimeSpan]::FromMilliseconds([math]::Round($_ * 1000)).ToString('hh\:mm\:ss\.fff') }) -join ';')
            Write-Host "Chapters: $($chapters.Count + 1), $(if ($own) { 'from the source' } else { "one every $ChapterMinutes min" })"
        }
    }

    # Sound and subtitles are packed the way they go on the disc and measured, so that nothing about them is guessed. The
    # rest was measured on finished discs: the packets of a disc add 192/184 to the video and about 100 bytes to each
    # picture, and its tables take 92 kB per second. A player reads 188 of the 192 bytes.
    $around = 92000 + 2 * 100 * $fpsMap[$fpsKey].Val
    $aroundKbps = $around * 8 / 1000 * 188 / 192
    $seconds = $duration * $(if ($slow) { 1.001 } else { 1 })
    $others = 0
    $limited = -not $NoLimits -or $userPeak
    if ($limited -or $discBytes) {
        Add-Type -Path (Join-Path $root 'tools\Bd3dPacer.cs') -IgnoreWarnings
        $room = $DiscRate - $aroundKbps - $(if ($DiscRate -gt 48000) { [Bd3dPacer]::Allowance } else { 0 })
        $viewRoom = 48000 - $aroundKbps
        if ($Output -eq 'iso' -and $metaLines.Count -gt 3) {
            Write-Host 'Measuring sound and subtitles ...'
            $othersMeta = Join-Path $temp 'others.meta'
            $othersFile = Join-Path $temp 'others.m2ts'
            [System.IO.File]::WriteAllText($othersMeta, ((@('MUXOPT') + ($metaLines | Select-Object -Skip 3)) -join "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
            $ErrorActionPreference = 'Continue'
            $othersLog = & $tsmuxer $othersMeta $othersFile 2>&1 | ForEach-Object { "$_" }
            $othersExit = $LASTEXITCODE
            $ErrorActionPreference = $prevEap
            if ($othersExit -ne 0 -or -not (Test-Path -LiteralPath $othersFile)) { $failed = $true; throw "Measuring sound and subtitles failed: $(($othersLog | Select-Object -Last 3) -join ' '). Files kept in $temp" }
            $others = (Get-Item -LiteralPath $othersFile).Length
            $room = [Bd3dPacer]::RoomForVideo($othersFile, $room)
            $viewRoom = [Bd3dPacer]::RoomForVideo($othersFile, $viewRoom)
            Remove-Item -LiteralPath $othersFile
        }
    }

    # Read rate: only the total counts, both views, sound, subtitles and overhead together. The video peak is what the
    # busiest stretch of sound and subtitles leaves. tsMuxeR can cap each view's clip on its own only, so each may use the
    # whole rate there, and Bd3dPacer.cs then holds the sum of both.
    $rateArgs = ''
    $around = $others + 1e7 + $seconds * $around
    if ($limited) {
        $videoRoom = [int][math]::Floor($room * 184 / 188)
        if (-not $userPeak -and $Output -eq 'iso') {
            $MaxBitrate = [math]::Min($limits.Most, $videoRoom)
            if ($MaxBitrate -lt 8000) { throw "Sound and subtitles leave only $videoRoom kb/s for the video. Use a source with fewer tracks." }
        }
        # The preset knows its own limits; only others are passed on.
        if ($Split -ne 'auto') { $rateArgs += " --mvc-split $Split" }
        if ($NoLimits -or $MaxBitrate -ne $limits.Video) { $rateArgs += " --mvc-combined-vbv-maxrate $MaxBitrate" }
        if ($NoLimits -or $BufSize -ne $limits.Buffer) { $rateArgs += " --mvc-combined-vbv-bufsize $BufSize" }
        # The clip of the first view carries the sound and subtitles too, and may have 48 Mb/s.
        $viewMost = [int][math]::Floor($viewRoom * 184 / 188)
        if (-not $userPeak -and $viewMost -lt [math]::Min(40000, $MaxBitrate)) { $rateArgs += " --vbv-maxrate $viewMost" }
        if ($MaxBitrate -gt $videoRoom) {
            $DiscRate = [int][math]::Ceiling($DiscRate + ($MaxBitrate - $videoRoom) * 188 / 184)
            if (-not $NoLimits) { Write-Warning "A video peak of $MaxBitrate kb/s needs a read rate of $DiscRate kb/s, above the $($limits.Rate) of -Target $Target." }
        }
        # One clip may use the whole rate, up to 48 Mb/s; the pacer sets the final times, so this cap makes nothing late.
        $clipRate = if ($DiscRate -le 64000) { [math]::Min($DiscRate, 48000) } else { $DiscRate }
        # tsMuxeR sends pictures 500 ms ahead, which can overfill the player's 30 Mbit buffer.
        if ($Output -eq 'iso' -and -not $NoLimits) { $metaLines[0] += " --maxbitrate=$clipRate --vbv-len=300" }
        Write-Host "Video peak $MaxBitrate kb/s, buffer $BufSize kbit"
        # No quality, bitrate or size asked for: use the whole rate. Two passes keep hard pictures much better there than CRF.
        if (-not $NoLimits -and $TargetBitrate -le 0 -and $Crf -lt 0 -and -not $discBytes -and $X264Args -notmatch '--(crf|qp|pass|bitrate|mvc-combined-bitrate)\b') {
            $TargetBitrate = [int](0.98 * $MaxBitrate)
            $TwoPass = $true
        }
        if ($Output -eq 'iso' -and -not $discBytes -and $TargetBitrate -gt 0 -and $seconds -gt 0) {
            $isoGuess = $around + $seconds * $TargetBitrate * 1000 / 8 * 192 / 184
            Write-Host ("Size  : about {0:N1} GB" -f ($isoGuess / 1e9))
            if ($isoGuess -gt 50050629632) { Write-Warning 'That is more than a BD50 holds. -DiscSize BD50 makes it fit.' }
        }
    }
    else { Write-Host 'No bitrate limits' }

    # What the disc has left for the video; its file system takes 10 MB at most.
    if ($discBytes) {
        if ($duration -le 0) { throw 'The length of the source is unknown, so its share of a disc cannot be worked out.' }
        # Two passes came out up to 3 % over the target in tests; 7 % margin keeps it to one round.
        $videoRoomBytes = ($discBytes * 0.93 - $around) * 184 / 192
        $videoMostBytes = ($discBytes * 0.998 - $around) * 184 / 192
        $TargetBitrate = [int][math]::Floor([math]::Max(0.0, $videoRoomBytes) * 8 / $seconds / 1000)
        Write-Host ("Disc  : {0:N2} GB; sound and subtitles take {1:N2} GB, which leaves {2} kb/s for the video" -f ($discBytes / 1e9), ($others / 1e9), $TargetBitrate)
        if ($TargetBitrate -lt 4000) { throw 'That is too little for both eyes. Use a larger disc or a source with fewer sound tracks.' }
        # Two-pass needs room between the average and the peak to spread the bits.
        if ((-not $NoLimits -or $userPeak) -and $TargetBitrate -gt 0.98 * $MaxBitrate) {
            $TargetBitrate = [int](0.98 * $MaxBitrate)
            Write-Host "        More than the peak of the disc allows; the video gets $TargetBitrate kb/s and the disc is not filled."
        }
    }

    $planeArgs = if ($ownPlanes.Count) { " --mvc-plane-json `"$(Format-Bat $planeFile)`"" } else { '' }
    $encodeArgs = "--demuxer raw --input-res $res --input-csp i420 --fps $fpsX264 $presetArgs --mvc-layout $($layout.Layout)$(if ($SwapEyes) { ' --mvc-swap-eyes' })$(if ($Preset) { " --preset $Preset" }) --force-cfr --output-csp i420$(if ($TargetBitrate -gt 0) { " --mvc-combined-bitrate $TargetBitrate" } elseif ($Crf -ge 0) { " --crf $($Crf.ToString([Globalization.CultureInfo]::InvariantCulture))" })$(if ($subPlane) { " --mvc-plane 0:$SubDepth" })$planeArgs$rateArgs --colorprim bt709 --transfer bt709 --colormatrix bt709 $X264Args"
    $inputArgs = "-i `"$(Format-Bat $inputFull)`""
    $stripSei = ''
    # Some ffmpeg builds reject H.264 streams that carry both container and in-band stereo metadata; the SEI is not needed for decoding.
    $probeBat = Join-Path $temp 'probe.bat'
    $probeLine = "`"$(Format-Bat $ffmpeg)`" -v error -y -t 1 -i `"$(Format-Bat $inputFull)`" $(Format-Bat $vf) -f null - > `"$(Format-Bat $temp)\probe.log`" 2>&1"
    [System.IO.File]::WriteAllText($probeBat, "@echo off`r`nchcp 65001 >nul`r`n$probeLine`r`nexit /b %errorlevel%`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $probeProc = Start-Process -FilePath 'cmd.exe' -ArgumentList "/c `"$probeBat`"" -PassThru -Wait -WindowStyle Hidden
    $probeFailed = ($probeProc.ExitCode -ne 0) -or ((Get-Content "$temp\probe.log" -Raw -ErrorAction SilentlyContinue) -match 'Task finished with error|Conversion failed|Error')
    if ($probeFailed) {
        if ($vs.codec_name -ne 'h264') { throw "ffmpeg cannot filter this input: $((Get-Content "$temp\probe.log" -Tail 5) -join ' ')" }
        Write-Host 'Input decode needs SEI stripping; using a two-stage pipe.'
        $stripSei = "`"$(Format-Bat $ffmpeg)`" -v error -i `"$(Format-Bat $inputFull)`" -map 0:v:0 -c copy -bsf:v filter_units=remove_types=6 -f matroska - 2> `"$(Format-Bat $temp)\strip.log`" | "
        $inputArgs = '-f matroska -i -'
    }
    $feed = "$stripSei`"$(Format-Bat $ffmpeg)`" -y -progress `"$(Format-Bat $temp)\ffmpeg_progress.txt`" $inputArgs $(Format-Bat $vf) -f rawvideo -pix_fmt yuv420p - 2> `"$(Format-Bat $temp)\ffmpeg.log`""
    $x264Exe = "`"$(Format-Bat $x264)`""
    $again = $false
    while ($true) {
        # The file is UTF-8, and cmd reads it in the old code page unless told so: names with letters beyond ASCII would break.
        $lines = @('@echo off', 'chcp 65001 >nul', "set `"PATH=$(Format-Bat $pathDirs);%PATH%`"")
        if ($TwoPass) {
            $stats = "$(Format-Bat $temp)\pass.log"
            if (-not $again) {
                $lines += "$feed | $x264Exe $encodeArgs --pass 1 --stats `"$stats`" -o NUL - > `"$(Format-Bat $temp)\encode.log`" 2>&1"
                $lines += 'if errorlevel 1 exit /b 1'
            }
            $lines += "$feed | $x264Exe $encodeArgs --pass 2 --stats `"$stats`" -o `"$(Format-Bat $mvcTemp)`" - >> `"$(Format-Bat $temp)\encode.log`" 2>&1"
        } else {
            $lines += "$feed | $x264Exe $encodeArgs -o `"$(Format-Bat $mvcTemp)`" - > `"$(Format-Bat $temp)\encode.log`" 2>&1"
        }
        $batContent = ($lines -join "`r`n") + "`r`n"
        [System.IO.File]::WriteAllText($bat, $batContent, (New-Object System.Text.UTF8Encoding($false)))
        $proc = Start-Process -FilePath 'cmd.exe' -ArgumentList "/c `"$bat`"" -PassThru -WindowStyle Hidden
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not $proc.HasExited) {
            $pf = "$temp\ffmpeg_progress.txt"
            if (Test-Path -LiteralPath $pf) {
                $pl = Get-Content -LiteralPath $pf -Tail 40 -ErrorAction SilentlyContinue
                $fl = $pl | Where-Object { $_ -match '^frame=' } | Select-Object -Last 1
                $ot = $pl | Where-Object { $_ -match '^out_time_ms=' } | Select-Object -Last 1
                $fnum = 0
                if ($fl -match 'frame=(\d+)') { $fnum = [int]$matches[1] }
                $pct = -1
                $status = "frame $fnum"
                if ($ot -and $duration -gt 0) {
                    $sec = 0
                    try { $sec = [double]($ot -replace 'out_time_ms=', '') / 1000000.0 } catch { }
                    $pct = [math]::Max(0, [math]::Min(100, [math]::Round(($sec / $duration) * 100, 1)))
                    $status = "frame $fnum, $pct%, elapsed $([int]$sw.Elapsed.TotalSeconds)s"
                }
                Write-Progress -Activity 'Encoding MVC' -Status $status -PercentComplete $pct
            }
            Start-Sleep -Milliseconds 500
        }
        $proc.WaitForExit()
        Write-Progress -Activity 'Encoding MVC' -Completed
        if ($proc.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $mvcTemp) -or (Get-Item -LiteralPath $mvcTemp).Length -eq 0) {
            $failed = $true
            $msg = "Encoding failed (exit code $($proc.ExitCode)). Logs kept in $temp`n--- x264 ---`n" + ((Get-Content "$temp\encode.log" -Tail 15 -ErrorAction SilentlyContinue) -join "`n") + "`n--- ffmpeg ---`n" + ((Get-Content "$temp\ffmpeg.log" -Tail 15 -ErrorAction SilentlyContinue) -join "`n")
            throw $msg
        }
        if (-not $discBytes) { break }
        $videoBytes = (Get-Item -LiteralPath $mvcTemp).Length
        if ($videoBytes -le $videoMostBytes) { break }
        # The margin makes this unlikely. The first pass stays valid, so only the second is repeated.
        if ($again) { $failed = $true; throw "The video does not fit the disc. Files kept in $temp" }
        $again = $true
        $TargetBitrate = [int]($TargetBitrate * $videoRoomBytes / $videoBytes * 0.98)
        $encodeArgs = $encodeArgs -replace '--mvc-combined-bitrate \d+', "--mvc-combined-bitrate $TargetBitrate"
        Write-Warning "The video came out too large for the disc; repeating the second pass at $TargetBitrate kb/s."
    }

    if ($Output -eq 'mvc') {
        $finalMvc = Join-Path $OutDir ($outName + '.mvc')
        Copy-Item -LiteralPath $mvcTemp -Destination $finalMvc -Force
        Write-Host "Created $finalMvc"
        return
    }

    [System.IO.File]::WriteAllText($metaPath, ($metaLines -join "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))

    $finalIso = Join-Path $OutDir ($outName + '.iso')
    $ErrorActionPreference = 'Continue'
    & $tsmuxer $metaPath $finalIso 2>&1 | ForEach-Object { "$_" } | Tee-Object -Variable muxLog | Out-Host
    $muxExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($muxExit -ne 0 -or -not (Test-Path -LiteralPath $finalIso)) { $failed = $true; throw "tsMuxeR failed. Files kept in $temp" }
    if (-not $NoLimits) {
        # Windows PowerShell takes compiler warnings for errors. Without this step the disc is not valid, so do not leave it.
        try {
            Add-Type -Path (Join-Path $root 'tools\Bd3dPacer.cs') -IgnoreWarnings
            $pace = [Bd3dPacer]::Run($finalIso, $DiscRate, $clipRate)
            # A peak of your own is your choice; otherwise a player could run out of room, and the disc is not valid.
            if ($pace.StoredMbit -gt 30 -and -not $userPeak) { throw ("A player would have to store {0:N1} Mbit of a view, and has room for 30. The video is kept in $temp" -f $pace.StoredMbit) }
        }
        catch { $failed = $true; Remove-Item -LiteralPath $finalIso -ErrorAction SilentlyContinue; throw }
        Write-Host ("Read rate held to {0} kb/s for both eyes together; {1:P1} of the packets sent earlier, by at most {2:N0} ms (start {3:N0} ms)" -f $DiscRate, ($pace.Moved / $pace.Packets), $pace.LargestShiftMs, $pace.StartShiftMs)
        Write-Host ("A player stores up to {0:N1} of 30 Mbit of each view" -f $pace.StoredMbit)
        if ($pace.StoredMbit -gt 30) { Write-Warning 'This is more than a Blu-ray 3D player has to have. Lower -MaxBitrate.' }
    }
    (Get-Content (Join-Path $temp 'encode.log') -ErrorAction SilentlyContinue) -match 'kb/s total' | Out-Host
    Write-Host "Created $finalIso"
    if ($discBytes) {
        $isoBytes = (Get-Item -LiteralPath $finalIso).Length
        Write-Host ("Disc  : {0:N2} of {1:N2} GB used ({2:P1})" -f ($isoBytes / 1e9), ($discBytes / 1e9), ($isoBytes / $discBytes))
        if ($isoBytes -gt $discBytes) { Write-Warning 'The ISO is larger than the disc.' }
    }
}
finally {
    if (-not $failed -and -not $KeepTemp) {
        Start-Sleep -Seconds 1
        for ($retry = 0; $retry -lt 10; $retry++) {
            try { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction Stop }; break } catch { Start-Sleep -Milliseconds 500 }
        }
    }
}
