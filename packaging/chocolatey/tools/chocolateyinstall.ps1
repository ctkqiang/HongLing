# HongLing（红绫）Chocolatey 安装脚本：先确保 Ruby 可用，再通过 RubyGems 安装 hongling 并创建垫片。
$ErrorActionPreference = 'Stop'

$packageName = 'hongling'
$version = '0.2.0'

$gem = Get-Command gem -ErrorAction SilentlyContinue
if (-not $gem) {
  $ruby = Get-Command ruby -ErrorAction SilentlyContinue
  if ($ruby) {
    $candidate = Join-Path (Split-Path $ruby.Source -Parent) 'gem.bat'
    if (Test-Path $candidate) { $gem = $candidate }
  }
}
if (-not $gem) {
  throw 'Ruby / RubyGems was not found. Install Ruby 3.2+ first (for example: choco install ruby) and re-run this package.'
}

$gemArgs = @('install', $packageName, '--no-document', '--version', $version)
if ($gem -is [System.Management.Automation.CommandInfo]) {
  & $gem.Source @gemArgs
} else {
  & $gem @gemArgs
}
if ($LASTEXITCODE -ne 0) { throw "gem install $packageName failed with exit code $LASTEXITCODE" }

$gemDir = (& gem environment gemdir).Trim()
$exe = Join-Path $gemDir "bin\hongling.bat"
if (-not (Test-Path $exe)) {
  $exe = Join-Path $gemDir 'bin\hongling'
}
if (-not (Test-Path $exe)) {
  throw "Installed gem but could not locate the hongling executable under $gemDir\bin"
}
Install-BinFile -Name 'hongling' -Path $exe
Write-Host 'HongLing (红绫) installed. Run `hongling init` to choose 中文 or English, then `hongling tui`.' -ForegroundColor Green
