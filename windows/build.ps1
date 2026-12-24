# Build a self-contained Windows x64 executable. Run with PowerShell 5.1+.
param([switch]$SkipTests, [switch]$NativeProbe, [switch]$NoRestore, [string]$Version = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $root
try {
    $cli = 'dotnet'
    if (Test-Path -LiteralPath 'build\.dotnet\dotnet.exe') {
        $env:DOTNET_ROOT = (Resolve-Path -LiteralPath 'build\.dotnet').Path
        $env:DOTNET_CLI_HOME = (Resolve-Path -LiteralPath 'build').Path
        $env:NUGET_PACKAGES = Join-Path $env:DOTNET_CLI_HOME 'packages'
        $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
        $cli = Join-Path $env:DOTNET_ROOT 'dotnet.exe'
    }
    $extra = @()
    if ($NoRestore) { $extra += '--no-restore' }
    if (!$SkipTests) {
        & $cli build windows\Tests\Checks.csproj -c Release --nologo @extra
        if ($LASTEXITCODE) { throw 'Test build failed' }
        & .\windows\Tests\bin\Release\net10.0-windows\Checks.exe
        if ($LASTEXITCODE) { throw 'Tests failed' }
        if ($NativeProbe) {
            & .\windows\Tests\bin\Release\net10.0-windows\Checks.exe --native
            if ($LASTEXITCODE) { throw 'Native checks failed' }
        }
    }
    $publishArgs = @()
    if ($Version) { $publishArgs += "-p:Version=$Version" }
    & $cli publish windows\Xingzhe\Xingzhe.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true --nologo -o dist @extra @publishArgs
    if ($LASTEXITCODE) { throw 'Publish failed' }
    Copy-Item -LiteralPath 'LICENSE','windows\README.md' -Destination 'dist'
} finally {
    Pop-Location
}
