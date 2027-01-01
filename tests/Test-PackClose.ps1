$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$assembly = [Reflection.Assembly]::LoadFrom((Join-Path (Split-Path $PSScriptRoot) 'dist\FX Brush Viewer.exe'))
$root = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('FXPackClose-' + [guid]::NewGuid()))).FullName
$app = [Windows.Application]::new()
$app.ShutdownMode = 'OnExplicitShutdown'
$dispatcher = [Windows.Threading.Dispatcher]::CurrentDispatcher
[Threading.SynchronizationContext]::SetSynchronizationContext([Windows.Threading.DispatcherSynchronizationContext]::new($dispatcher))
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$benchType = [BrushViewer.Workbench]
$ctor = $benchType.GetConstructor($flags,$null,[type[]]@([string]),$null)
$prompt = $benchType.GetField('confirmPackClose',$flags)
$packType = $assembly.GetType('BrushViewer.BrushPack')
$projectType = $assembly.GetType('BrushViewer.PackProject')
$dialogType = $assembly.GetType('BrushViewer.PackCloseDialog')
$none = [Threading.CancellationToken]::None
$path = "$root\Saved.fxbrushpack"

function Assert-PackClose([bool]$ok,[string]$message) {
    if (!$ok) { throw "Pack close test failed - $message" }
}

function Update-Ui {
    $dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ApplicationIdle,[Action]{})
}

function New-Workbench([string]$language) {
    [IO.File]::WriteAllText("$root\language.txt",$language)
    $theme = if ($language -eq 'de') { 'light' } else { 'dark' }
    [IO.File]::WriteAllText("$root\appearance.txt",$theme)
    $script:bench = $ctor.Invoke(@("$root\appearance.txt"))
    $script:window = $bench.Window
    $script:pack = $benchType.GetField('pack',$flags).GetValue($bench)
    $script:items = $packType.GetField('Items',$flags).GetValue($pack)
    $window.Show()
    Update-Ui
}

function Add-Tips {
    $entry = [BrushViewer.BrushEntry].GetConstructor($flags,$null,
        [type[]]@([BrushViewer.BrushTip],[int],[int],[string],[bool],[string]),$null)
    $entries = [BrushViewer.BrushEntry[]]@(foreach ($n in 0,1) {
        $tip = [BrushViewer.BrushTip]::new()
        $tip.Width = 2; $tip.Height = 1; $tip.Spacing = 25
        $tip.Name = "Tip $n"; $tip.Alpha = [byte[]]@(255,$n)
        $entry.Invoke(@($tip,$n,0,"$root\source.gih",$true,$null))
    })
    $null = $packType.GetMethod('Add',$flags).Invoke($pack,(,$entries))
    $packType.GetMethod('Move',$flags).Invoke($pack,@($items[1],-1))
    $packType.GetMethod('Rename',$flags).Invoke($pack,@($items[0],'New tip'))
}

function Test-Dirty { $packType.GetProperty('IsDirty',$flags).GetValue($pack) }

function Click-Button($button) {
    $button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent,$button))
}

function Invoke-Prompt([string]$choice,[string]$caption) {
    $state = @{ seen = $false }
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(35)
    $timer.Add_Tick({
        $dialog = $window.OwnedWindows | Where-Object IsVisible | Select-Object -First 1
        if (!$dialog) { return }
        $timer.Stop()
        try {
            $state.seen = $true
            Assert-PackClose ($dialog.FindName('Discard').Content -ceq $caption) 'localized discard button'
            Assert-PackClose ($dialog.Background.Color -eq $window.Background.Color) 'prompt inherits the current theme'
            foreach ($id in 'Discard','Cancel','Save') {
                $button = $dialog.FindName($id)
                Assert-PackClose ($button.ActualWidth -gt 0 -and $button.TranslatePoint([Windows.Point]::new($button.ActualWidth,0),$dialog).X -le $dialog.ActualWidth) "$id fits"
            }
            if ($choice -eq 'Close') { $dialog.Close() }
            else { Click-Button $dialog.FindName($choice) }
        } catch { $state.error = $_; $dialog.Close() }
    })
    try { $timer.Start(); $window.Close() } finally { $timer.Stop() }
    if ($state.error) { throw $state.error }
    Assert-PackClose $state.seen 'expected close prompt'
}

function Test-SaveOnClose([bool]$locked) {
    $dialog = $dialogType.GetConstructors($flags)[0].Invoke(@($window,$pack))
    $view = $dialogType.GetField('window',$flags).GetValue($dialog)
    $state = @{}
    $prompt.SetValue($bench,[Func[bool]]{ $dialogType.GetMethod('ShowDialog',$flags).Invoke($dialog,@()) })
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(30)
    $timer.Add_Tick({
        try {
            if (!$state.task) {
                $state.task = $dialogType.GetMethod('Save',$flags).Invoke($dialog,@($path,$locked))
                if (!$state.task.IsCompleted) {
                    Assert-PackClose (!$view.FindName('Discard').IsEnabled) 'no discard during save'
                    $view.Close()
                    Assert-PackClose $view.IsVisible 'title bar waits for pending save'
                }
            } elseif ($state.task.IsCompleted) {
                Assert-PackClose ($locked -and $view.FindName('Result').Text -like 'Could not save*') 'save error visible'
                $view.Close()
            }
        } catch { $state.error = $_; $view.Close() }
    })
    try { $timer.Start(); $window.Close() } finally { $timer.Stop() }
    if ($state.error) { throw $state.error }
    Assert-PackClose ($state.task -and $state.task.IsCompleted) 'save returned before exit'
    $null = $state.task.GetAwaiter().GetResult()
    Assert-PackClose ($window.IsVisible -eq $locked -and (Test-Dirty) -eq $locked) 'exit only after successful save'
}

function Test-EditorClose([bool]$cancel) {
    $type = $assembly.GetType('BrushViewer.PackWindow')
    $editor = $type.GetConstructors($flags)[0].Invoke(@($window,$pack))
    $view = $type.GetField('window',$flags).GetValue($editor)
    $view.Show()
    $pending = [Threading.Tasks.TaskCompletionSource[string]]::new()
    $state = @{}
    $work = [Func[Threading.CancellationToken,IProgress[int],Threading.Tasks.Task[string]]]{
        param($token,$progress)
        $state.token = $token
        return $pending.Task
    }
    try {
        $op = $type.GetMethod('RunOperation',$flags).Invoke($editor,@('Save','Saving',2,$work))
        $view.Close()
        Assert-PackClose ($view.IsVisible -and !$state.token.IsCancellationRequested) 'editor close waits for write'
        if ($cancel) {
            Click-Button $view.FindName('PackCloseButton')
            Assert-PackClose $state.token.IsCancellationRequested 'explicit cancellation'
            $pending.SetCanceled()
        } else { $pending.SetResult($path) }
        Update-Ui
        Assert-PackClose ($op.IsCompleted -and $view.IsVisible -eq $cancel) 'only success honors deferred close'
        if ($cancel) {
            Assert-PackClose ($view.FindName('PackStatus').Text -like '*abgebrochen*' -and (Test-Dirty)) 'canceled editor stays open with changes'
        }
    } finally { if ($view.IsVisible) { $view.Close() } }
}

try {
    New-Workbench 'de'
    Add-Tips
    Invoke-Prompt 'Cancel' 'Verwerfen'
    Invoke-Prompt 'Close' 'Verwerfen'
    Assert-PackClose ($window.IsVisible -and (Test-Dirty) -and $items.Count -eq 2 -and $items[0].Name -eq 'New tip') 'cancel keeps source, order and changes'
    Test-EditorClose $true
    Test-EditorClose $false
    $benchType.GetMethod('BeginExport',$flags).Invoke($bench,@())
    $window.Close()
    Assert-PackClose $window.IsVisible 'export defers close'
    $state = @{ count = 0 }
    $prompt.SetValue($bench,[Func[bool]]{ $state.count++; $false })
    $benchType.GetMethod('FinishExport',$flags).Invoke($bench,@())
    $benchType.GetMethod('BeginExport',$flags).Invoke($bench,@())
    $benchType.GetMethod('FinishExport',$flags).Invoke($bench,@())
    Assert-PackClose ($state.count -eq 1 -and $window.IsVisible -and (Test-Dirty)) 'cancel clears deferred close'
    Test-SaveOnClose $false
    $loaded = $projectType.GetMethod('Read',[Reflection.BindingFlags]'Static,NonPublic').Invoke($null,@($path,$none))
    New-Workbench 'en'
    $packType.GetMethod('Load',$flags).Invoke($pack,@($loaded,$path))
    Assert-PackClose ($items.Count -eq 2 -and $items[0].Name -eq 'New tip' -and !(Test-Dirty)) 'saved project reopens unchanged'
    $prompt.SetValue($bench,[Func[bool]]{ $false })
    $window.Close()
    Assert-PackClose (!$window.IsVisible) 'clean project exits without asking'
    New-Workbench 'en'
    $packType.GetMethod('Load',$flags).Invoke($pack,@($loaded,$path))
    while ($items.Count) { $packType.GetMethod('Remove',$flags).Invoke($pack,@($items[0])) }
    Invoke-Prompt 'Cancel' 'Discard'
    Assert-PackClose ($window.IsVisible -and (Test-Dirty)) 'emptied existing project is protected'
    $hash = (Get-FileHash $path).Hash
    $lock = [IO.File]::OpenRead($path)
    try { Test-SaveOnClose $true } finally { $lock.Dispose() }
    Assert-PackClose ((Get-FileHash $path).Hash -eq $hash) 'locked destination preserved'
    $prompt.SetValue($bench,[Func[bool]]{ $true })
    $window.Close()
    New-Workbench 'en'
    Add-Tips
    Invoke-Prompt 'Discard' 'Discard'
    Assert-PackClose (!$window.IsVisible) 'explicit discard exits'
    Write-Output 'OK: pack close, cancel, discard, save, locked destination, emptied and clean projects, deferred export and editor close.'
} finally {
    if ($window -and $window.IsVisible) {
        $prompt.SetValue($bench,[Func[bool]]{ $true })
        $window.Close()
    }
    foreach ($file in [IO.Directory]::EnumerateFiles($root)) { [IO.File]::Delete($file) }
    [IO.Directory]::Delete($root)
}
