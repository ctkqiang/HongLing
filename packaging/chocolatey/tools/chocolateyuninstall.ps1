# HongLing（红绫）Chocolatey 卸载脚本：移除垫片并卸载 gem。
$ErrorActionPreference = 'Continue'

Uninstall-BinFile -Name 'hongling'
$gem = Get-Command gem -ErrorAction SilentlyContinue
if ($gem) {
  & $gem.Source uninstall hongling -x -a -n --no-document 2>$null
}
