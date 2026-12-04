# Starts the app and asks its windows what an accessibility client asks,
# from the first moment, to see whether that closes it. Diagnostic only.
param([string]$Exe)

$ErrorActionPreference = 'Continue'
$logs = Join-Path $env:APPDATA 'com.example\training_timer\logs'
Add-Type -ReferencedAssemblies 'Accessibility' -TypeDefinition (Get-Content (Join-Path $PSScriptRoot 'Probe.cs') -Raw)
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

function Reports { @(Get-ChildItem -Path $logs -Filter 'lpt_crash_*.txt' -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) }

function Start-App([hashtable]$Variables) {
  foreach ($name in 'LPT_SELFTEST', 'LPT_SELFTEST_SECONDS', 'LPT_CRASH_TEST', 'LPT_CRASH_TEST_SECONDS') {
    Remove-Item "Env:$name" -ErrorAction SilentlyContinue
  }
  foreach ($name in $Variables.Keys) { Set-Item "Env:$name" $Variables[$name] }
  Start-Process -FilePath $Exe -PassThru
}

function Walk-Uia($Element, [int]$Depth, [ref]$Budget) {
  if ($Budget.Value -le 0 -or $Depth -gt 6) { return }
  $Budget.Value--
  $null = $Element.Current.Name
  $null = $Element.Current.ControlType
  $null = $Element.Current.BoundingRectangle
  $walker = [System.Windows.Automation.TreeWalker]::RawViewWalker
  $child = $walker.GetFirstChild($Element)
  while ($null -ne $child -and $Budget.Value -gt 0) {
    Walk-Uia $child ($Depth + 1) $Budget
    $child = $walker.GetNextSibling($child)
  }
}

# Asks every Flutter window of the processes until the time is over or one
# of them is gone.
function Watch($Processes, [int]$Seconds, [string]$How) {
  $deadline = (Get-Date).AddSeconds($Seconds)
  $said = @{}
  $asked = 0
  while ((Get-Date) -lt $deadline) {
    if (@($Processes | Where-Object { $_.HasExited }).Count -gt 0) { break }
    if ($How -eq 'none') { Start-Sleep -Milliseconds 200; continue }
    foreach ($p in $Processes) {
      foreach ($hwnd in [Probe]::WindowsOf([uint32]$p.Id)) {
        $class = [Probe]::ClassOf($hwnd)
        if (-not $class.StartsWith('FLUTTER')) { continue }
        $answer = ''
        if ($How -eq 'msaa') {
          $answer = [Probe]::Ask($hwnd)
        } else {
          try {
            $element = [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
            $budget = 120
            Walk-Uia $element 0 ([ref]$budget)
            $answer = " uia walked $(120 - $budget) elements"
            $null = [System.Windows.Automation.AutomationElement]::FocusedElement
          } catch {
            $answer = " uia <$($_.Exception.GetType().Name)>"
          }
        }
        $asked++
        $key = "$($p.Id) $class"
        if ($said[$key] -ne $answer) {
          $said[$key] = $answer
          Write-Host ("    {0:HH:mm:ss.fff} pid {1} {2}:{3}" -f (Get-Date), $p.Id, $class, $answer)
        }
      }
    }
    Start-Sleep -Milliseconds 30
  }
  Write-Host "    asked $asked times"
}

function Finish($Processes, $Before, [string]$Name) {
  $closed = $false
  foreach ($p in $Processes) {
    if ($p.HasExited) {
      $closed = $true
      Write-Host ("  pid {0} CLOSED BY ITSELF: exit code 0x{1:X8}" -f $p.Id, $p.ExitCode)
    } else {
      Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
      $null = $p.WaitForExit(10000)
    }
  }
  Start-Sleep -Seconds 2
  foreach ($report in (Reports | Where-Object { $Before -notcontains $_ })) {
    $closed = $true
    Write-Host "  REPORT $report"
    Get-Content (Join-Path $logs $report) | ForEach-Object { Write-Host "    $_" }
  }
  if ($closed) { $script:closes += $Name }
}

$script:closes = @()
$plan = @(
  @{ Name = 'plain, msaa'; Variables = @{}; Seconds = 12; How = 'msaa'; Times = 3 }
  @{ Name = 'plain, uia'; Variables = @{}; Seconds = 12; How = 'uia'; Times = 2 }
  @{ Name = 'self-test, msaa'; Variables = @{ LPT_SELFTEST = '1'; LPT_SELFTEST_SECONDS = '120' }; Seconds = 25; How = 'msaa'; Times = 2 }
  @{ Name = 'self-test, uia'; Variables = @{ LPT_SELFTEST = '1'; LPT_SELFTEST_SECONDS = '120' }; Seconds = 25; How = 'uia'; Times = 1 }
)
foreach ($step in $plan) {
  for ($i = 1; $i -le $step.Times; $i++) {
    Write-Host "== $($step.Name) ($i)"
    $before = Reports
    $p = Start-App $step.Variables
    Watch @($p) $step.Seconds $step.How
    Finish @($p) $before $step.Name
  }
}

foreach ($how in 'none', 'none', 'msaa') {
  Write-Host "== two instances, $how"
  $before = Reports
  $first = Start-App @{}
  Watch @($first) 6 $how
  $second = Start-App @{}
  Watch @($first, $second) 10 $how
  Finish @($first, $second) $before "two instances, $how"
}

for ($i = 1; $i -le 2; $i++) {
  Write-Host "== started 3 s after one that crashed ($i)"
  $crashed = Start-App @{ LPT_CRASH_TEST = 'callback'; LPT_CRASH_TEST_SECONDS = '6' }
  $null = $crashed.WaitForExit(60000)
  Write-Host ("  the first one ended with 0x{0:X8}" -f $crashed.ExitCode)
  Start-Sleep -Seconds 3
  $before = Reports
  $p = Start-App @{}
  Watch @($p) 10 'none'
  Finish @($p) $before 'after a crash'
}

Write-Host '== log of the day'
Get-ChildItem -Path $logs -Filter 'lpt_*.log' -ErrorAction SilentlyContinue | ForEach-Object { Get-Content $_.FullName | Select-Object -Last 60 }
Write-Host "== closes: $($script:closes.Count) ($($script:closes -join '; '))"
