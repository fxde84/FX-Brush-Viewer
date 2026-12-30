param([switch] $Independent, [string] $SampleFolder, [string] $Collection, [string] $ScreenshotFolder)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -TypeDefinition @'
using System;
using System.Threading;

// Count bytes near the output limit without allocating a 512 MiB buffer.
public sealed class OffsetStream : System.IO.MemoryStream
{
    private readonly long offset;
    public OffsetStream(long offset) { this.offset = offset; }
    public override long Position
    {
        get { return offset + base.Position; }
        set { base.Position = value - offset; }
    }
}

public sealed class StopAbrExport : IProgress<int>
{
    public readonly CancellationTokenSource Source = new CancellationTokenSource();
    public void Report(int count) { if (count == 1) Source.Cancel(); }
}
'@
$app = [Reflection.Assembly]::LoadFrom((Join-Path $PSScriptRoot '..\dist\FX Brush Viewer.exe'))
$static = [Reflection.BindingFlags]'Static,NonPublic'
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$planType = $app.GetType('BrushViewer.AbrPlan')
$create = $planType.GetMethod('Create', $static)
$save = $app.GetType('BrushViewer.AbrExport').GetMethod('Save', $static)
$none = [Threading.CancellationToken]::None
$directory = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('FX-AbrExport-' + [guid]::NewGuid().ToString('N'))))
$dispatcher = [Windows.Threading.Dispatcher]::CurrentDispatcher
[Threading.SynchronizationContext]::SetSynchronizationContext([Windows.Threading.DispatcherSynchronizationContext]::new($dispatcher))
$ui = [Windows.Application]::new()
$ui.ShutdownMode = 'OnExplicitShutdown'
$sha = [Security.Cryptography.SHA256]::Create()

function Assert-AbrExport($ok, $label) {
    if (!$ok) { throw "ABR export failed - $label" }
}

function Get-AbrPlans($file) {
    $lib = [BrushViewer.BrushFiles]::Read($file)
    $create.Invoke($null, (,$lib.Presets))
}

function ConvertTo-AbrRows($selection) {
    $rows = [Array]::CreateInstance($planType, $selection.Count)
    for ($i = 0; $i -lt $rows.Length; $i++) { $rows[$i] = $selection[$i] }
    return ,$rows
}

function Save-AbrSelection($selection, [string] $file, $overwrite = $false, $token = $none, $progress = $null) {
    $rows = ConvertTo-AbrRows $selection
    $save.Invoke($null, @($rows, $file, $overwrite, $token, $progress))
}

function Assert-AbrRejected($action, [type] $kind) {
    try { & $action } catch {
        if (!$kind.IsInstanceOfType($_.Exception.GetBaseException())) { throw }
        return
    }
    throw "Expected $kind"
}

function Get-AlphaDigest([byte[]] $pixels) {
    [BitConverter]::ToString($sha.ComputeHash($pixels)).Replace('-','').ToLowerInvariant()
}

function Test-AbrSelection($selection, $file, $count, $samples) {
    Assert-AbrExport ($selection.Count -eq $count) "$file expected $count, got $($selection.Count)"
    Save-AbrSelection $selection $file
    $lib = [BrushViewer.AbrReader]::Read($file)
    Assert-AbrExport (!$lib.Warnings.Count -and $lib.Presets.Count -eq $count -and $lib.Brushes.Count -eq $samples) "$file structure"
    $expected = for ($i = 0; $i -lt $count; $i++) {
        $p = $selection[$i]
        $source = $planType.GetField('Tip',$flags).GetValue($p)
        $pixels = $source.Alpha
        if (!$pixels) {
            $pixels = [byte[]]::new($source.Width * $source.Height)
            $bgra = $source.Bgra
            for ($j = 0; $j -lt $pixels.Length; $j++) { $pixels[$j] = 255 - $bgra[$j*4] }
        }
        $digest = Get-AlphaDigest $pixels
        $preset = $lib.Presets[$i]
        $tip = $preset.Resources[0].Tip
        Assert-AbrExport ($preset.Name -ceq $p.Name -and $tip.Width -eq $source.Width -and $tip.Height -eq $source.Height -and
            (Get-AlphaDigest $tip.Alpha) -ceq $digest) "name, dimensions and alpha at $i"
        $values = @{}
        foreach ($setting in $preset.Settings) { $values[($setting.Origin -split '[/ ]')[1]] = $setting.Display }
        Assert-AbrExport ($values.ContainsKey('Spcn') -and $values.ContainsKey('Dmtr') -and $values.ContainsKey('Angl')) 'units'
        @{name=$p.Name; width=$tip.Width; height=$tip.Height; digest=$digest;
          spacing=$planType.GetField('Spacing',$flags).GetValue($p)
          angle=$planType.GetField('Angle',$flags).GetValue($p)
          size=$planType.GetField('Diameter',$flags).GetValue($p)}
    }
    if ($Independent) {
        $json = Join-Path $directory.FullName 'expected.json'
        [IO.File]::WriteAllText($json,(ConvertTo-Json -InputObject @($expected) -Compress))
        node (Join-Path $PSScriptRoot 'check-abr.cjs') $file $json
        if ($LASTEXITCODE) { throw 'Independent ABR check failed' }
    }
    "OK FX $count presets with $samples distinct masks, names, order and exact pixels, $((Get-Item $file).Length) bytes"
}

function Test-AbrLimit($selection, [long] $offset) {
    $stream = [OffsetStream]::new($offset)
    try {
        $writer = $app.GetType('BrushViewer.AbrExport')
        $instance = $writer.GetConstructors($flags)[0].Invoke(@($stream))
        $rows = ConvertTo-AbrRows $selection
        $writer.GetMethod('Write',$flags).Invoke($instance,@($rows,$none,$null))
        Assert-AbrExport ($stream.Position -eq 512MB) 'exactly 512 MiB'
    } finally { $stream.Dispose() }
}

function Invoke-AbrClick($control) {
    $control.GetType().GetMethod('OnClick', $flags).Invoke($control, @())
    $dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]{})
}

function Test-AbrDialog($lang,$theme) {
    $appearance = Join-Path $directory.FullName 'appearance.txt'
    [IO.File]::WriteAllText((Join-Path $directory.FullName 'language.txt'),$lang)
    [IO.File]::WriteAllText($appearance,$theme)
    $ctor = [BrushViewer.Workbench].GetConstructor($flags,$null,[type[]]@([string]),$null)
    $bench = $ctor.Invoke(@([string]$appearance))
    $main = $bench.Window
    $main.Show()
    $load = $bench.OpenFilesAsync([string[]]@($single,$bundle,(Join-Path $PSScriptRoot 'conversion.abr')))
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (!$load.IsCompleted -and $clock.Elapsed.TotalSeconds -lt 15) {
        $dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ApplicationIdle,[Action]{})
    }
    Assert-AbrExport ($load.IsCompleted -and !$load.IsFaulted) 'load'
    $view = $main.FindName('ProcreateHost').Content
    $button = $view.FindName('Convert')
    $view.FindName('Search').Text = 'FXSpace'
    Assert-AbrExport ($button.Content -match 'Krita') 'other direction'
    $view.FindName('Search').Text = 'Twin'
    Assert-AbrExport ($button.IsVisible -and $button.Content -match 'Photoshop') 'filtered action'
    $script:dialogError = $null
    $script:checkedDialog = $false
    $null = $dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle,[Action]{
        $w = $main.OwnedWindows[0]
        try {
            Assert-AbrExport ($w.Title -match 'ABR 6.2' -and !$w.FindName('Single').IsVisible -and
                $w.FindResource('AtelierIsDark') -eq ($theme -eq 'dark')) 'direction and theme'
            $rows = $w.FindName('Rows')
            Assert-AbrExport ($rows.Items.Count -eq 2 -and $rows.Items[0].Image.PixelWidth -eq 4) 'filtered raster preview'
            Assert-AbrExport ($w.FindName('SourceLabel').Text -eq 'Krita' -and $w.FindName('TargetLabel').Text -eq 'Photoshop') 'columns'
            Invoke-AbrClick $w.FindName('All')
            $saveButton = $w.FindName('Save')
            $word = if ($lang -eq 'de') { 'Experimentell' } else { 'Experimental' }
            Assert-AbrExport (!$saveButton.IsEnabled -and $w.Title -cmatch $word -and $w.FindName('Notice').Text -cmatch $word) 'localized warning'
            Invoke-AbrClick $w.FindName('Accept')
            Assert-AbrExport ($saveButton.IsEnabled -and $w.FindName('Losses').ToolTip -match 'Textur') 'losses and confirmation'
            if ($ScreenshotFolder) {
                $image = [Windows.Media.Imaging.RenderTargetBitmap]::new([int]$w.ActualWidth,[int]$w.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32)
                $image.Render($w)
                $encoder = [Windows.Media.Imaging.PngBitmapEncoder]::new()
                $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($image))
                $file = [IO.File]::Create((Join-Path $ScreenshotFolder "abr-$lang-$theme.png"))
                try { $encoder.Save($file) } finally { $file.Dispose() }
            }
            Invoke-AbrClick $w.FindName('None')
            Assert-AbrExport (!$saveButton.IsEnabled -and !$w.FindName('Accept').IsChecked) 'reconfirm changes'
            $script:checkedDialog = $true
        } catch { $script:dialogError = $_ }
        finally { if ($w) { $w.Close() } }
    })
    Invoke-AbrClick $button
    if ($script:dialogError) { throw $script:dialogError }
    Assert-AbrExport $script:checkedDialog 'actual conversion dialog'
    $main.Close()
    "OK $lang $theme"
}

try {
    $single = [string](Join-Path $directory.FullName 'raster.kpp')
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'raster.kpp') -Destination $single
    $bundle = Join-Path $PSScriptRoot 'raster.bundle'
    $plans = @(Get-AbrPlans $single) + @(Get-AbrPlans $bundle)
    $valid = @($plans | Where-Object Available)
    Assert-AbrExport ($plans.Count -eq 11 -and ($valid.Name -join '/') -like '*/Twin/Twin/Square/Odd/Limit') 'eligible tips'
    foreach ($case in 'sample.bundle','single.kpp') {
        Assert-AbrExport (!@(Get-AbrPlans (Join-Path $PSScriptRoot $case) | Where-Object Available).Count) 'unsafe, color, preview, ambiguous and missing'
    }
    $sourceHash = (Get-FileHash $single).Hash
    $bundleHash = (Get-FileHash $bundle).Hash
    $target = Join-Path $directory.FullName 'test.abr'
    Test-AbrSelection $valid $target 6 4
    $header = [IO.File]::ReadAllBytes($target)
    Assert-AbrExport (($header[0..3] -join ',') -eq '0,6,0,2') 'modern header'
    $back = [BrushViewer.AbrReader]::Read($target)
    $unicode = ([string][char]0xd6) + 'l & ' + [char]0x58a8 + ' ' + [char]::ConvertFromUtf32(0x1f58c)
    Assert-AbrExport ($back.Presets[0].Name -ceq $unicode) 'Unicode and XML escape'
    $field = $app.GetType('BrushViewer.BrushSetting').GetField('Value',$flags)
    foreach ($i in 0..4) {
        $settings = @{}
        foreach ($setting in $back.Presets[$i].Settings) { $settings[($setting.Origin -split '[/ ]')[1]] = $field.GetValue($setting) }
        Assert-AbrExport ([math]::Abs($settings.Spcn - @(1,50,60,25,25)[$i]) -lt 0.01 -and
            [math]::Abs($settings.Angl - @(0,90,-45,0,0)[$i]) -lt 0.1 -and
            $settings.Dmtr -eq @(4,8,4,2,3)[$i]) "numeric values at $i"
    }
    $offset = 512MB - (Get-Item $target).Length
    Test-AbrLimit $valid $offset
    Assert-AbrRejected { Test-AbrLimit $valid ($offset + 1) } ([IO.InvalidDataException])
    Assert-AbrRejected { Test-AbrLimit $valid (512MB - 32) } ([IO.InvalidDataException])
    $hash = (Get-FileHash $target).Hash
    Save-AbrSelection $valid $target $true
    Assert-AbrExport ((Get-FileHash $target).Hash -eq $hash) 'stable sample IDs and descriptor fingerprints'
    $stop = [StopAbrExport]::new()
    Assert-AbrRejected { Save-AbrSelection $valid $target $true $stop.Source.Token $stop } ([OperationCanceledException])
    Assert-AbrExport $stop.Source.IsCancellationRequested 'cancel during writing'
    $stop.Source.Dispose()
    Assert-AbrRejected { Save-AbrSelection (@($valid[0]) * 20001) $target $true } ([IO.InvalidDataException])
    Assert-AbrRejected { Save-AbrSelection $valid $target } ([IO.IOException])
    Assert-AbrRejected { Save-AbrSelection @($plans[5]) $target $true } ([IO.InvalidDataException])
    Assert-AbrRejected { Save-AbrSelection $valid $single $true } ([IO.InvalidDataException])
    Assert-AbrRejected { Save-AbrSelection $valid $target $true ([Threading.CancellationToken]::new($true)) } ([OperationCanceledException])
    Assert-AbrExport ((Get-FileHash $single).Hash -eq $sourceHash) 'source preserved'
    $locked = [IO.File]::Open($target, 'Open', 'Read', 'None')
    try { Assert-AbrRejected { Save-AbrSelection $valid $target $true } ([IO.IOException]) }
    finally { $locked.Dispose() }
    $changed = Join-Path $directory.FullName 'changed.kpp'
    Copy-Item -LiteralPath $single -Destination $changed
    $copy = @(Get-AbrPlans $changed)
    [IO.File]::AppendAllText($changed,'changed')
    Assert-AbrRejected { Save-AbrSelection $copy $target $true } ([IO.IOException])
    Assert-AbrExport ((Get-FileHash $target).Hash -eq $hash -and !@(Get-ChildItem $directory.FullName -Filter '*.tmp').Count) 'safe write'
    Save-AbrSelection @($valid[0]) $target $true
    Assert-AbrExport (([BrushViewer.AbrReader]::Read($target)).Presets.Count -eq 1) 'confirmed replacement'
    Assert-AbrExport ((Get-FileHash $bundle).Hash -eq $bundleHash) 'bundle preserved'
    if ($SampleFolder) {
        $all = @(Get-ChildItem -LiteralPath $SampleFolder -File | Where-Object Extension -in '.kpp','.bundle' | ForEach-Object { Get-AbrPlans $_.FullName })
        Assert-AbrExport ($all.Count -eq 261) 'reference files'
        Test-AbrSelection @($all | Where-Object Available) (Join-Path $directory.FullName 'references.abr') 44 35
    }
    if ($Collection) {
        $batch = @(Get-AbrPlans $Collection | Where-Object Available)
        Test-AbrSelection $batch (Join-Path $directory.FullName 'collection.abr') 190 88
    }
    foreach ($lang in 'de','en') { foreach ($theme in 'light','dark') { Test-AbrDialog $lang $theme } }
} finally {
    $ui.Shutdown()
    $sha.Dispose()
    if ($directory.Parent.FullName.TrimEnd('\') -eq [IO.Path]::GetTempPath().TrimEnd('\') -and $directory.Name -like 'FX-AbrExport-*') {
        $directory.Delete($true)
    }
}
