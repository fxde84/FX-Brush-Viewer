param([switch]$Stress)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem, PresentationFramework
$app = [Reflection.Assembly]::LoadFrom((Join-Path (Split-Path $PSScriptRoot) 'dist\FX Brush Viewer.exe'))
$instance = [Reflection.BindingFlags]'Instance,NonPublic'
$static = [Reflection.BindingFlags]'Static,NonPublic'
$language = $app.GetType('BrushViewer.AppText').GetProperty('English',$static)
$directory = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('FXLimits-' + [guid]::NewGuid()))).FullName
$bundle = "$directory\test.bundle"
$set = "$directory\test.brushset"

function Assert-Limit([bool]$ok,[string]$message) {
    if (!$ok) { throw "Import limit test failed - $message" }
}

function Read-Sample($zip,[string]$name) {
    $stream = $zip.GetEntry($name).Open()
    $copy = [IO.MemoryStream]::new()
    try { $stream.CopyTo($copy); return ,$copy.ToArray() }
    finally { $copy.Dispose(); $stream.Dispose() }
}

function Write-Member($zip,[string]$name,[byte[]]$data) {
    $stream = $zip.CreateEntry($name).Open()
    try { $stream.Write($data,0,$data.Length) } finally { $stream.Dispose() }
}

function New-Bundle([int]$count,[byte[]]$png) {
    $zip = [IO.Compression.ZipArchive]::new([IO.File]::Create($bundle),'Create')
    try {
        $manifest = '<m:manifest xmlns:m="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0">'
        $manifest += '<m:file-entry m:full-path="brushes/ink.png"/>'
        Write-Member $zip 'brushes/ink.png' $png
        foreach ($n in 1..$count) {
            $name = "paintoppresets/$n.kpp"
            $manifest += '<m:file-entry m:full-path="' + $name + '"/>'
            Write-Member $zip $name $kpp
        }
        Write-Member $zip 'META-INF/manifest.xml' ([Text.Encoding]::UTF8.GetBytes($manifest + '</m:manifest>'))
    } finally { $zip.Dispose() }
}

function New-BrushSet([int]$count,[byte[]]$png) {
    $zip = [IO.Compression.ZipArchive]::new([IO.File]::Create($set),'Create')
    try {
        $plist = '<plist><dict><key>brushes</key><array>'
        foreach ($n in 1..$count) {
            $plist += "<string>tip$n</string>"
            Write-Member $zip "tip$n/Shape.png" $png
        }
        Write-Member $zip 'brushset.plist' ([Text.Encoding]::UTF8.GetBytes($plist + '</array></dict></plist>'))
    } finally { $zip.Dispose() }
}

function Test-Selection([string]$file,[long]$bytes) {
    $read = [BrushViewer.Workbench].GetMethod('ReadFiles',$static)
    $paths = [Collections.Generic.HashSet[string]]::new()
    foreach ($delta in -1,0,1) {
        $used = [long](512MB - $bytes + $delta)
        $batch = $read.Invoke($null,@([string[]]@($file),$paths,0,$used,[Threading.CancellationToken]::None,$null))
        if ($delta -le 0) {
            Assert-Limit ($batch.Libraries.Count -eq 1 -and !$batch.Warnings.Count) "$file accepted at $delta"
        } else {
            Assert-Limit (!$batch.Libraries.Count -and $batch.Warnings.Count -eq 1 -and
                $batch.Warnings[0].Message -match '512 MiB') "$file beyond combined budget"
        }
    }
}

# Leave only the last few bytes available to exercise the actual decoders on small fixtures.
function Read-Krita([long]$remaining) {
    $type = $app.GetType('BrushViewer.KritaReader')
    $reader = [Activator]::CreateInstance($type,$true)
    $type.GetField('remaining',$instance).SetValue($reader,$remaining)
    return $type.GetMethod('Load',$instance).Invoke($reader,@($bundle))
}

function Read-Procreate([long]$remaining) {
    $type = $app.GetType('BrushViewer.ProcreateReader')
    $archive = [IO.Compression.ZipFile]::OpenRead($set)
    try {
        $reader = $type.GetConstructors($instance)[0].Invoke(@($archive))
        $type.GetField('remainingBytes',$instance).SetValue($reader,$remaining)
        foreach ($id in 'tip1','tip2') {
            $type.GetMethod('ReadBrush',$instance).Invoke($reader,@("$id/",$id))
        }
        return $type.GetField('library',$instance).GetValue($reader)
    } finally { $archive.Dispose() }
}

function Assert-Partial($library,[int]$tips,[int]$count,[string]$pattern) {
    Assert-Limit ($library.Brushes.Count -eq $tips -and $library.Presets.Count -eq $count) "expected $tips of $count"
    Assert-Limit ($library.Presets[$tips].Resources[0].Detail -match $pattern) 'localized limit on the first omitted tip'
    Assert-Limit ($library.Warnings.Count -and !@($library.Warnings | Where-Object { $_ -notmatch $pattern }).Count) 'only capacity warnings'
}

function New-Pixels([int]$width,[int]$height) {
    $tip = [BrushViewer.BrushTip]::new()
    $tip.Name = 'Shared'
    $tip.Width = $width; $tip.Height = $height
    $tip.Bgra = [byte[]]::new($width * $height * 4)
    $file = "$directory\$width-$height.png"
    [BrushViewer.BrushImages]::Save($tip,$file,'Png',$false)
    return ,[IO.File]::ReadAllBytes($file)
}

try {
    $sample = [IO.Compression.ZipFile]::OpenRead((Join-Path $PSScriptRoot 'sample.bundle'))
    try {
        $kpp = Read-Sample $sample 'paintoppresets/two.kpp'
        $ink = Read-Sample $sample 'brushes/ink.png'
    } finally { $sample.Dispose() }

    New-Bundle 2 $ink
    New-BrushSet 2 $ink
    # Each PNG occupies 8 bytes. Krita adds a 4-byte thumbnail for each preset.
    Test-Selection $bundle 24
    Test-Selection $set 16
    foreach ($english in $false,$true) {
        $language.SetValue($null,$english)
        $pattern = if ($english) { '512 MiB limit' } else { 'Grenze von 512 MiB' }
        foreach ($extra in 0,1) {
            foreach ($lib in (Read-Krita (24+$extra)),(Read-Procreate (16+$extra))) {
                Assert-Limit ($lib.Brushes.Count -eq 2 -and !$lib.Warnings.Count) 'exact or below image budget'
            }
        }
        Assert-Partial (Read-Krita 23) 1 2 $pattern
        Assert-Partial (Read-Krita 12) 1 2 $pattern
        Assert-Partial (Read-Procreate 15) 1 2 $pattern
        Assert-Partial (Read-Procreate 8) 1 2 $pattern
    }
    Write-Output 'OK: DE/EN, retained tips and presets, combined and per-file budgets below, at and above the limit.'

    # Independent bundle inflation limit, including repeated use of the same archive entry.
    $stream = [IO.File]::OpenRead($bundle)
    $archive = [IO.Compression.ZipArchive]::new($stream,'Read')
    try {
        $type = $app.GetType('BrushViewer.KritaBundle')
        $reader = $type.GetConstructors($instance)[0].Invoke(@($stream,$archive))
        $type.GetField('remaining',$instance).SetValue($reader,$ink.LongLength)
        $read = $type.GetMethod('Read',$instance)
        $null = $read.Invoke($reader,@('brushes/ink.png',$ink.Length))
        $limited = $false
        try { $null = $read.Invoke($reader,@('brushes/ink.png',$ink.Length)) }
        catch { $limited = $_.Exception.GetBaseException().Message -match '512 MiB.*decompressed' }
        Assert-Limit $limited 'separate bundle decompression warning'
    } finally { $archive.Dispose(); $stream.Dispose() }

    New-Bundle 2 ([byte[]]$ink[0..30])
    $bad = [BrushViewer.BrushFiles]::Read($bundle)
    Assert-Limit (!$bad.Brushes.Count -and $bad.Warnings.Count -eq 2 -and
        $bad.Presets[0].Resources[0].Detail -eq 'Damaged or unsupported resource') 'corrupt PNG remains a data error'
    New-BrushSet 2 ([byte[]]$ink[0..30])
    $bad = [BrushViewer.BrushFiles]::Read($set)
    Assert-Limit (!$bad.Brushes.Count -and $bad.Warnings.Count -and
        ($bad.Warnings -join ' ') -notmatch '512 MiB') 'damaged Procreate PNG is not a memory warning'
    Write-Output 'OK: decompression budget and damaged Krita and Procreate resources are distinct.'

    if ($Stress) {
        $png = New-Pixels 1024 1024
        New-Bundle 132 $png
        $lib = [BrushViewer.BrushFiles]::Read($bundle)
        Assert-Partial $lib 127 132 '512 MiB'
        Assert-Limit ($lib.Warnings.Count -eq 5) 'five omitted shared tips'
        $lib = $null; [GC]::Collect()

        # 1023 x 1025 pixels plus one preview pixel use exactly 4 MiB per preset.
        New-Bundle 129 (New-Pixels 1023 1025)
        $lib = [BrushViewer.BrushFiles]::Read($bundle)
        Assert-Partial $lib 128 129 '512 MiB'
        Assert-Limit ($lib.Presets[127].Preview -and !$lib.Presets[128].Preview) 'last fitting preview retained'
        $lib = $null; [GC]::Collect()

        New-BrushSet 129 $png
        Assert-Partial ([BrushViewer.BrushFiles]::Read($set)) 128 129 '512 MiB'
        Write-Output 'OK: actual 512 MiB boundary, Krita 127/132 and 128/129, Procreate 128/129.'
    }
} finally {
    foreach ($file in [IO.Directory]::EnumerateFiles($directory)) { [IO.File]::Delete($file) }
    [IO.Directory]::Delete($directory)
}
