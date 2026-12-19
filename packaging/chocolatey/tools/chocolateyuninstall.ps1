# HunTian（混天绫）Chocolatey 卸载脚本：移除垫片并卸载 gem。
$ErrorActionPreference = 'Continue'

Uninstall-BinFile -Name 'huntian'
$gem = Get-Command gem -ErrorAction SilentlyContinue
if ($gem) {
  & $gem.Source uninstall huntian -x -a -n --no-document 2>$null
}
