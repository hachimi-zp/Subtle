$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
$OutDir = Join-Path $RootDir "dist\Subtle-Windows-x64"

Write-Host "==> 1. Running Subtle.Core tests..."
dotnet test (Join-Path $RootDir "windows\Subtle.Core.Tests\Subtle.Core.Tests.csproj") -c Release

Write-Host "==> 2. Publishing Subtle.exe (self-contained win-x64)..."
dotnet publish (Join-Path $RootDir "windows\Subtle.App\Subtle.App.csproj") `
  -c Release `
  -r win-x64 `
  --self-contained true `
  -p:PublishSingleFile=true `
  -p:IncludeNativeLibrariesForSelfExtract=true `
  -p:EnableCompressionInSingleFile=true `
  -o $OutDir

Write-Host "==> Done! Launch: $OutDir\Subtle.exe"
