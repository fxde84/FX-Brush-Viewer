param([switch] $Independent, [switch] $Stress, [string] $SampleFolder, [string] $Collection, [string] $ScreenshotFolder)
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
$field = $app.GetType('BrushViewer.BrushSetting').GetField('Value',$flags)

$settingKey = $app.GetType('BrushViewer.BrushSetting').GetField('Key',$flags)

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

function Get-AbrDynamics($plan) {
    $brush = $planType.GetField('Brush',$flags).GetValue($plan)
    $d = @{}
    foreach ($option in 'Size','Opacity','Rotation') {
        $sensor = $brush.GetType().GetField($option,$flags).GetValue($brush)
        $control = $sensor.GetType().GetField('Control',$flags).GetValue($sensor).ToString()
        $percent = $sensor.GetType().GetField('Percent',$flags).GetValue($sensor)
        if ($control -eq 'Pressure') { $d[$option.ToLowerInvariant()] = $percent }
        if ($control -eq 'Random') {
            if ($option -eq 'Size') { $d.random = $percent } else { $d.angle = $percent }
        }
    }
    return $d
}

function Test-AbrDynamics($preset,$d) {
    $values = @{}
    foreach ($s in $preset.Settings) { $values[$settingKey.GetValue($s)] = $field.GetValue($s) }
    $expected = @{}
    if ($d.ContainsKey('size') -or $d.ContainsKey('random') -or $d.ContainsKey('angle')) {
        $expected.AbrDynamics = 1
        $expected.AbrSizeMinimum = [double]$d.size
        $expected.AbrSizeJitter = [double]$d.random
        $expected.AbrAngleJitter = [double]$d.angle
        if ($d.ContainsKey('size')) { $expected.AbrSizePressure = 1 }
    }
    if ($d.ContainsKey('opacity')) {
        $expected.AbrTransfer = 1
        $expected.AbrOpacityPressure = 1
        $expected.AbrOpacityMinimum = $d.opacity
        $expected.AbrOpacityJitter = 0
    }
    foreach ($key in $expected.Keys) {
        Assert-AbrExport ($values.ContainsKey($key) -and [math]::Abs($values[$key] - $expected[$key]) -lt 0.00001) "$($preset.Name) $key"
    }
    foreach ($key in 'AbrSizePressure','AbrOpacityPressure','AbrDynamics','AbrTransfer','AbrScatter','AbrFlowJitter','AbrAngleControl') {
        Assert-AbrExport ($values.ContainsKey($key) -eq $expected.ContainsKey($key)) "$($preset.Name) unexpected $key"
    }
}

function Test-AbrCoverage($plans,$counts,$unchangedHash) {
    $options = @($plans | ForEach-Object { Get-AbrDynamics $_ })
    $actual = foreach ($key in 'size','opacity','random','angle') {
        @($options | Where-Object { $_.ContainsKey($key) }).Count
    }
    Assert-AbrExport (($actual -join '/') -eq $counts) "size/opacity/size jitter/angle jitter $actual"
    $plain = @($plans | Where-Object { !(Get-AbrDynamics $_).Count })
    $file = Join-Path $directory.FullName "plain-$($plans.Count).abr"
    Save-AbrSelection $plain $file
    Assert-AbrExport ((Get-FileHash $file).Hash -eq $unchangedHash) 'v0.16.0 bytes without dynamics'
    "OK dynamics $counts, $($plain.Count) unchanged presets"
}

function Test-AbrSelection($selection, $file, $count, $samples) {
    Assert-AbrExport ($selection.Count -eq $count) "$file expected $count, got $($selection.Count)"
    Save-AbrSelection $selection $file
    $lib = [BrushViewer.AbrReader]::Read($file)
    Assert-AbrExport (!$lib.Warnings.Count -and $lib.Presets.Count -eq $count -and $lib.Brushes.Count -eq $samples) "$file structure"
    $expected = for ($i = 0; $i -lt $count; $i++) {
        $p = $selection[$i]
        $preset = $lib.Presets[$i]
        $computed = $planType.GetField('Computed',$flags).GetValue($p)
        $row = @{name=$p.Name; computed=$computed; dynamics=(Get-AbrDynamics $p)}
        Test-AbrDynamics $preset $row.dynamics
        $fields = @{Spcn='Spacing'; Dmtr='Diameter'; Angl='Angle'; Rndn='Roundness'}
        if ($computed) { $fields.Hrdn = 'Hardness' }
        $values = @{}
        foreach ($setting in $preset.Settings) {
            $values[($setting.Origin -split '[/ ]')[1]] = $field.GetValue($setting)
        }
        foreach ($key in $fields.Keys) {
            $wanted = $planType.GetField($fields[$key],$flags).GetValue($p)
            Assert-AbrExport ($values.ContainsKey($key) -and [math]::Abs($values[$key] - $wanted) -lt 0.0001) "$key at $i"
        }
        $row.spacing = $values.Spcn
        $row.angle = $values.Angl
        $row.size = $values.Dmtr
        Assert-AbrExport ($preset.Name -ceq $p.Name -and $values.Intr -eq 1) "name and spacing at $i"
        if ($computed) {
            Assert-AbrExport (!$preset.Resources[0].Tip -and $preset.Settings.Origin -contains 'computedBrush/Hrdn #Prc' -and
                $preset.Preview) "computed descriptor without a mask at $i"
            $row.hardness = $values.Hrdn
            $row.roundness = $values.Rndn
            $row
            continue
        }
        $source = $planType.GetField('Tip',$flags).GetValue($p)
        $pixels = $source.Alpha
        if (!$pixels) {
            $pixels = [byte[]]::new($source.Width * $source.Height)
            $bgra = $source.Bgra
            for ($j = 0; $j -lt $pixels.Length; $j++) { $pixels[$j] = 255 - $bgra[$j*4] }
        }
        $digest = Get-AlphaDigest $pixels
        $tip = $preset.Resources[0].Tip
        Assert-AbrExport ($tip.Width -eq $source.Width -and $tip.Height -eq $source.Height -and
            (Get-AlphaDigest $tip.Alpha) -ceq $digest) "dimensions and alpha at $i"
        $row.width = $tip.Width
        $row.height = $tip.Height
        $row.digest = $digest
        $row
    }
    if ($Independent) {
        $json = Join-Path $directory.FullName 'expected.json'
        [IO.File]::WriteAllText($json,(ConvertTo-Json -InputObject @($expected) -Depth 4 -Compress))
        node (Join-Path $PSScriptRoot 'check-abr.cjs') $file $json
        if ($LASTEXITCODE) { throw 'Independent ABR check failed' }
    }
    "OK FX $count presets with $samples distinct masks, verified names, order, parameters and mask pixels, $((Get-Item $file).Length) bytes"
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

function Test-AbrDialog($lang,$theme,$filter) {
    $appearance = Join-Path $directory.FullName 'appearance.txt'
    [IO.File]::WriteAllText((Join-Path $directory.FullName 'language.txt'),$lang)
    [IO.File]::WriteAllText($appearance,$theme)
    $ctor = [BrushViewer.Workbench].GetConstructor($flags,$null,[type[]]@([string]),$null)
    $bench = $ctor.Invoke(@([string]$appearance))
    $main = $bench.Window
    $main.Show()
    $load = $bench.OpenFilesAsync([string[]]@($single,$bundle,$ellipse,$forms,$dynamics,(Join-Path $PSScriptRoot 'conversion.abr')))
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (!$load.IsCompleted -and $clock.Elapsed.TotalSeconds -lt 15) {
        $dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ApplicationIdle,[Action]{})
    }
    Assert-AbrExport ($load.IsCompleted -and !$load.IsFaulted) 'load'
    $view = $main.FindName('ProcreateHost').Content
    $button = $view.FindName('Convert')
    $view.FindName('Search').Text = 'FXSpace'
    Assert-AbrExport ($button.Content -match 'Krita') 'other direction'
    $view.FindName('Search').Text = $filter
    Assert-AbrExport ($button.IsVisible -and $button.Content -match 'Photoshop') 'filtered action'
    $script:dialogError = $null
    $script:checkedDialog = $false
    $null = $dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle,[Action]{
        $w = $main.OwnedWindows[0]
        try {
            Assert-AbrExport ($w.Title -match 'ABR 6.2' -and !$w.FindName('Single').IsVisible -and
                $w.FindResource('AtelierIsDark') -eq ($theme -eq 'dark')) 'direction and theme'
            $rows = $w.FindName('Rows')
            Assert-AbrExport ($rows.Items.Count -eq 2) 'filtered presets'
            if ($filter -eq 'DabControl') {
                $details = $w.FindName('Details').Items
                $label = if ($lang -eq 'de') { 'Deckkraft per Stiftdruck' } else { 'Opacity by pen pressure' }
                $approx = if ($lang -eq 'de') { 'Angen' } else { 'Approximate' }
                $pressure = @($details | Where-Object Property -ceq $label)
                Assert-AbrExport ($pressure.Count -eq 1 -and $pressure[0].Target -ceq 'Minimum 30 %' -and
                    $pressure[0].Status -cmatch $approx -and $details.Target -contains '35 %') 'pressure and angle'
                $rows.SelectedIndex = 1
                Assert-AbrExport ($details.Target -contains '75 %') 'size jitter'
                $rows.SelectedIndex = 0
            } elseif ($filter -eq 'Geometry') {
                $simulation = if ($lang -eq 'de') { 'FX-Simulation' } else { 'FX simulation' }
                Assert-AbrExport ($rows.Items[0].Image.PixelWidth -eq 95 -and
                    $w.FindName('Notice').Text -cmatch $simulation) 'simulated shape'
                $details = $w.FindName('Details').Items
                Assert-AbrExport ($details.Target -contains '50 %' -and $details.Target -contains '40 %' -and
                    $details.Target -contains 'Ellipse') 'shape details'
                $rows.SelectedIndex = 1
                Assert-AbrExport ($details.Target -contains $(if ($lang -eq 'de') { 'Kreis' } else { 'Circle' })) 'computed circle'
                $rows.SelectedIndex = 0
            } else {
                Assert-AbrExport ($rows.Items[0].Image.PixelWidth -eq 4 -and $w.FindName('Notice').Text -notmatch 'simulation') 'raster preview'
            }
            Assert-AbrExport ($w.FindName('SourceLabel').Text -eq 'Krita' -and $w.FindName('TargetLabel').Text -eq 'Photoshop') 'columns'
            Invoke-AbrClick $w.FindName('All')
            $saveButton = $w.FindName('Save')
            $word = if ($lang -eq 'de') { 'Experimentell' } else { 'Experimental' }
            Assert-AbrExport (!$saveButton.IsEnabled -and $w.Title -cmatch $word -and $w.FindName('Notice').Text -cmatch $word) 'localized warning'
            Invoke-AbrClick $w.FindName('Accept')
            Assert-AbrExport ($saveButton.IsEnabled -and $w.FindName('Losses').ToolTip -match $(if ($filter -eq 'DabControl') { 'Jitter' } else { 'Textur' })) 'losses and confirmation'
            if ($ScreenshotFolder) {
                $w.Height = 855
                $w.UpdateLayout()
                $image = [Windows.Media.Imaging.RenderTargetBitmap]::new([int]$w.Content.ActualWidth,[int]$w.Content.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32)
                $image.Render($w)
                $encoder = [Windows.Media.Imaging.PngBitmapEncoder]::new()
                $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($image))
                $prefix = if ($filter -eq 'DabControl') { 'abr-dynamics' } elseif ($filter -eq 'Geometry') { 'abr-form' } else { 'abr' }
                $file = [IO.File]::Create((Join-Path $ScreenshotFolder "$prefix-$lang-$theme.png"))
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
    "OK $lang $theme $filter"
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
    Assert-AbrExport ($hash -eq 'C1A36904A6FB37320BD9E28DDF2C8744C8CD01F81171431C8826F62351A0375F') 'v0.15.0 raster bytes'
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
    $ellipse = Join-Path $PSScriptRoot 'ellipse.kpp'
    $forms = Join-Path $PSScriptRoot 'forms.bundle'
    $shapes = @(Get-AbrPlans $ellipse) + @(Get-AbrPlans $forms)
    $accepted = @($shapes | Where-Object Available)
    Assert-AbrExport ($shapes.Count -eq 20 -and ($accepted.Name -join '/') -ceq 'Geometry/Geometry/Soft/Thin/Small') 'shape eligibility'
    $reasons = foreach ($blocked in $shapes | Where-Object { !$_.Available }) {
        $messages = $planType.GetField('Fields',$flags).GetValue($blocked)
        Assert-AbrExport (!$blocked.Image -and $messages[-1].Target) 'blocked shape has reason and no preview'
        $messages[-1].Target
    }
    Assert-AbrExport (@($reasons | Sort-Object -Unique).Count -ge 6) 'specific reasons for unsupported shapes'
    $pure = Join-Path $directory.FullName 'computed.abr'
    Test-AbrSelection $accepted $pure 5 0
    $read = [BrushViewer.AbrReader]::Read($pure)
    foreach ($preview in $accepted[3].Image, $read.Presets[3].Preview) {
        $stride = $preview.PixelWidth * 4
        $bytes = [byte[]]::new($stride * $preview.PixelHeight)
        $preview.CopyPixels($bytes,$stride,0)
        $middleRow = [int][Math]::Floor($preview.PixelHeight / 2)
        Assert-AbrExport ($bytes[$middleRow * $stride + 4 * [int][Math]::Floor($preview.PixelWidth / 2) + 3] -gt 0) 'thin ellipse visible before and after export'
    }
    foreach ($i in 0..4) {
        $values = @{}
        foreach ($s in $read.Presets[$i].Settings) { $values[($s.Origin -split '[/ ]')[1]] = $field.GetValue($s) }
        Assert-AbrExport ($values.Dmtr -eq @(64,64,64,2500,1)[$i] -and $values.Rndn -eq @(50,100,50,1,50)[$i] -and
            $values.Hrdn -eq @(40,100,0,40,40)[$i] -and [Math]::Abs($values.Angl - @(30,30,-30,0,30)[$i]) -lt 0.1 -and
            $values.Spcn -eq @(15,25,15,15,25)[$i]) "Krita shape parameters at $i"
    }
    Test-AbrSelection @($valid[0],$accepted[0],$valid[1],$accepted[1]) (Join-Path $directory.FullName 'mixed.abr') 4 1
    $before = (Get-FileHash $pure).Hash
    Assert-AbrRejected { Save-AbrSelection $shapes $pure $true } ([IO.InvalidDataException])
    $stop = [StopAbrExport]::new()
    Assert-AbrRejected { Save-AbrSelection $accepted $pure $true $stop.Source.Token $stop } ([OperationCanceledException])
    $stop.Source.Dispose()
    Assert-AbrExport ((Get-FileHash $pure).Hash -eq $before) 'cancelled or blocked shape export leaves target intact'
    # Round-trip the seven valid controls used for the Krita dab measurements.
    $controls = [BrushViewer.AbrReader]::Read((Join-Path $PSScriptRoot 'computed.abr'))
    $kritaPlan = $app.GetType('BrushViewer.KritaPlan')
    $outbound = $kritaPlan.GetMethod('Create',$static).Invoke($null,(,$controls.Presets))
    $seven = [Array]::CreateInstance($kritaPlan,7)
    [Array]::Copy($outbound,$seven,7)
    $middle = [string](Join-Path $directory.FullName 'controls.bundle')
    $app.GetType('BrushViewer.KritaExport').GetMethod('Save',$static).Invoke($null,@($seven,$middle,$true,$false,$none))
    $returned = Join-Path $directory.FullName 'returned.abr'
    Test-AbrSelection @(Get-AbrPlans $middle) $returned 7 0
    $roundTrip = [BrushViewer.AbrReader]::Read($returned)
    foreach ($i in 0..6) {
        $original = $controls.Presets[$i]
        $actual = $roundTrip.Presets[$i]
        Assert-AbrExport ($original.Name -ceq $actual.Name) 'round-trip order'
        foreach ($s in $original.Settings) {
            $found = @($actual.Settings | Where-Object Origin -eq $s.Origin)
            Assert-AbrExport ($found.Count -eq 1 -and [math]::Abs($field.GetValue($s) - $field.GetValue($found[0])) -lt 0.0001) "control $i $($s.Origin)"
        }
    }
    $dynamics = Join-Path $PSScriptRoot 'dynamics.bundle'
    $motion = @(Get-AbrPlans $dynamics)
    # Invalid curves must be reported separately from unsupported combinations.
    $resultField = $app.GetType('BrushViewer.ConversionField').GetField('Result',$flags)
    $sizeLabel = $app.GetType('BrushViewer.AppText').GetMethod('Get',$static).Invoke($null,@('AbrSizeSensor',[object[]]@()))
    foreach ($case in $motion | Where-Object Name -in 'Malformed','Combined','Disabled') {
        $fields = $planType.GetField('Fields',$flags).GetValue($case)
        $size = @($fields | Where-Object Property -eq $sizeLabel)
        if ($case.Name -eq 'Disabled') {
            Assert-AbrExport (!$size.Count) 'disabled sensor'
        } else {
            $state = if ($case.Name -eq 'Malformed') { 'Unknown' } else { 'Omitted' }
            Assert-AbrExport ($size.Count -eq 1 -and $resultField.GetValue($size[0]).ToString() -eq $state) "$($case.Name) loss"
        }
    }
    $motionFile = Join-Path $directory.FullName 'dynamics.abr'
    Test-AbrSelection $motion $motionFile 14 1
    $motionBack = [BrushViewer.AbrReader]::Read($motionFile)
    $cases = @{
        'DabControl A' = @{size=40; opacity=30; angle=35}
        'DabControl B' = @{random=75; angle=35}
        'Common' = @{opacity=62.5}
        'Separate' = @{size=0}
        'Malformed' = @{opacity=30}
    }
    foreach ($preset in $motionBack.Presets) {
        $wanted = $cases[$preset.Name]
        if (!$wanted) { $wanted = @{} }
        Test-AbrDynamics $preset $wanted
    }
    foreach ($name in $cases.Keys) { Assert-AbrExport ($motionBack.Presets.Name -contains $name) $name }
    Assert-AbrExport ((Get-FileHash $pure).Hash -eq '7E3C43CF0590C5E59E0AF7ADE530874C346E7D16AEB83F2382F938AC75341B94') 'v0.16.0 shape bytes'
    # Reuse the measured Krita controls. Combined size sensors and scatter must stay out.
    $source = [BrushViewer.AbrReader]::Read((Join-Path $PSScriptRoot 'motion.abr'))
    $outbound = $kritaPlan.GetMethod('Create',$static).Invoke($null,(,$source.Presets))
    $middle = [string](Join-Path $directory.FullName 'motion.bundle')
    $app.GetType('BrushViewer.KritaExport').GetMethod('Save',$static).Invoke($null,@($outbound,$middle,$true,$false,$none))
    $returned = Join-Path $directory.FullName 'motion.abr'
    Test-AbrSelection @(Get-AbrPlans $middle) $returned 15 0
    $controls = [BrushViewer.AbrReader]::Read($returned)
    $known = @{
        FXSizeLow=@{random=20}; FXSizeHigh=@{random=75}
        FXAngleLow=@{angle=5}; FXAngleHigh=@{angle=35}
        FXMinSize=@{size=40}; FXMinOpacity=@{opacity=30}
        FXCombined=@{angle=20; opacity=30}; FXDirection=@{angle=10}
    }
    foreach ($preset in $controls.Presets) {
        $wanted = $known[$preset.Name]
        if (!$wanted) { $wanted = @{} }
        Test-AbrDynamics $preset $wanted
    }
    if ($SampleFolder) {
        $all = @(Get-ChildItem -LiteralPath $SampleFolder -File | Where-Object Extension -in '.kpp','.bundle' | ForEach-Object { Get-AbrPlans $_.FullName })
        Assert-AbrExport ($all.Count -eq 261) 'reference files'
        Test-AbrSelection @($all | Where-Object Available) (Join-Path $directory.FullName 'references.abr') 68 35
        $expectedDynamics = @{
            'Sponge_texture'=@{size=78.3133}; 'b)_Basic-6_Details'=@{size=0}
            'd)_Ink-4_Pen_Rough'=@{size=0}; 'f)_Bristles-2_Flat_Rough'=@{size=0}
            'f)_Bristles-3_Large_Smooth'=@{size=77.1084}; 'f)_Dry_Roller'=@{size=48.5593}
            'h)_Chalk_Details'=@{size=24.0175}; 'y)_Texture_Big'=@{size=78.3133}
            'y)_Texture_Hair'=@{size=48.9083}; 'Texture_hair'=@{random=50.6024}
            'Bristle_frottis'=@{opacity=42.5703}; 'b)_Basic-2_Opacity'=@{opacity=0}
            'z)_Stamp_Bokeh'=@{opacity=0}; 'z)_Stamp_Vegetal'=@{opacity=0}
            'preset-stripes-vert-v2'=@{opacity=0}
            'FX_explode'=@{angle=100}; 'Splatter_thin'=@{angle=100}
            'y)_Texture_Spines'=@{angle=100}; 'y)_Texture_Splat'=@{angle=100}
            'y)_Texture_Spray'=@{opacity=61.0442; random=100; angle=100}
        }
        $real = [BrushViewer.AbrReader]::Read((Join-Path $directory.FullName 'references.abr'))
        foreach ($preset in $real.Presets) {
            $wanted = $expectedDynamics[$preset.Name]
            if (!$wanted) { $wanted = @{} }
            Test-AbrDynamics $preset $wanted
            $expectedDynamics.Remove($preset.Name)
        }
        Assert-AbrExport (!$expectedDynamics.Count) 'all expected reference controls present'
        Test-AbrCoverage @($all | Where-Object Available) '9/6/2/5' '781D6E027B634501F69DC28A89851613F1DEE9B65E9E7F3142E08E9F608FEF25'
        $raster = Join-Path $directory.FullName 'ref-raster.abr'
        Test-AbrSelection @($all | Where-Object { $_.Available -and !$planType.GetField('Computed',$flags).GetValue($_) }) $raster 44 35
        "Reference raster SHA-256 $((Get-FileHash $raster).Hash)"
    }
    if ($Collection) {
        $batch = @(Get-AbrPlans $Collection | Where-Object Available)
        Test-AbrSelection $batch (Join-Path $directory.FullName 'collection.abr') 217 88
        Test-AbrCoverage $batch '34/22/28/183' '9BE2FF5184002DF1ABBEAEB0894CE7ACFC9894B34069F65FE56DF202B69E10F6'
        $raster = Join-Path $directory.FullName 'batch-raster.abr'
        Test-AbrSelection @($batch | Where-Object { !$planType.GetField('Computed',$flags).GetValue($_) }) $raster 190 88
        "Collection raster SHA-256 $((Get-FileHash $raster).Hash)"
    }
    if ($Stress) {
        $large = Join-Path $directory.FullName 'many.abr'
        $many = @($accepted[3]) * 20000
        $timer = [Diagnostics.Stopwatch]::StartNew()
        Save-AbrSelection $many $large
        $timer.Stop()
        $length = (Get-Item $large).Length
        Assert-AbrExport ($length -lt 8MB) 'compact descriptors at maximum diameter'
        $lib = [BrushViewer.AbrReader]::Read($large)
        Assert-AbrExport (!$lib.Warnings.Count -and $lib.Presets.Count -eq 20000 -and !$lib.Brushes.Count) '20,000 computed presets'
        "OK 20000 shapes, $length bytes, $($timer.ElapsedMilliseconds) ms to save, process peak $([Diagnostics.Process]::GetCurrentProcess().PeakWorkingSet64) bytes"
    }
    foreach ($lang in 'de','en') {
        foreach ($theme in 'light','dark') {
            Test-AbrDialog $lang $theme 'Twin'
            Test-AbrDialog $lang $theme 'Geometry'
            Test-AbrDialog $lang $theme 'DabControl'
        }
    }
} finally {
    $ui.Shutdown()
    $sha.Dispose()
    if ($directory.Parent.FullName.TrimEnd('\') -eq [IO.Path]::GetTempPath().TrimEnd('\') -and $directory.Name -like 'FX-AbrExport-*') {
        $directory.Delete($true)
    }
}
