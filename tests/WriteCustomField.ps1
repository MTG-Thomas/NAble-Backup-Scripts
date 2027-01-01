#Requires -Version 5.1
# Run offline with pwsh -NoProfile -File tests/WriteCustomField.ps1
using namespace System.Management.Automation.Language

$ErrorActionPreference = 'Stop'
$scripts = @(
    'Monitoring/Cove.NinjaOne.Monitor.ps1'
    'LocalSpeedVault/Cove.NinjaOne.LSVSyncCheck.ps1'
    'Troubleshooting/Cove.NinjaOne.GetClientDiagnostics.ps1'
)

foreach ($script in $scripts) {
    $path = Join-Path $PSScriptRoot "../NinjaOne/$script"
    $errors = $null
    # The source is UTF-8 without a BOM, even on hosts with a legacy code page.
    $source = [IO.File]::ReadAllText($path)
    $ast = [Parser]::ParseInput($source, [ref]$null, [ref]$errors)
    if ($errors) { throw "Cannot parse $script. $errors" }

    # Isolate the override without loading or running the endpoint script.
    $guards = @($ast.EndBlock.Statements | Where-Object {
        $_ -is [IfStatementAst] -and
        $_.Clauses[0].Item1.Extent.Text -match '\$env:writeCustomField\b'
    })
    if ($guards.Count -ne 1) { throw "Expected one writeCustomField override in $script" }
    if ($guards[0].Find({
        param($node)
        $node -is [CommandAst] -or $node -is [InvokeMemberExpressionAst]
    }, $true)) { throw "Unexpected command or method in the override in $script" }

    # An untyped input keeps null and '' distinct even on Windows PowerShell 5.1.
    $guard = $guards[0].Extent.Text -replace '\$env:writeCustomField\b', '$override'
    $resolve = [scriptblock]::Create(('param([bool]$WriteCustomField, $override); {0}; $WriteCustomField' -f $guard))

    foreach ($initial in $false, $true) {
        $cases = @(
            @{ Name = 'absent'; Value = $null;   Expected = $initial }
            @{ Name = 'empty';  Value = '';      Expected = $initial }
            @{ Name = 'true';   Value = 'true';  Expected = $true }
            @{ Name = 'false';  Value = 'false'; Expected = $false }
            # These nonempty strings compare equal to '' in PowerShell.
            @{ Name = 'U+200B'; Value = [string][char]0x200B; Expected = $initial }
            @{ Name = 'U+00AD'; Value = [string][char]0x00AD; Expected = $initial }
            @{ Name = 'U+FEFF'; Value = [string][char]0xFEFF; Expected = $initial }
        )
        foreach ($case in $cases) {
            $actual = & $resolve $initial $case.Value
            if ($actual -isnot [bool] -or $actual -ne $case.Expected) {
                throw "$script with parameter $initial and $($case.Name) override returned $actual, expected $($case.Expected)"
            }
        }
    }
    Write-Output "$script passed all 14 writeCustomField cases."
}
