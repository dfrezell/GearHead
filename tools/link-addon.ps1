<#
.SYNOPSIS
  Link the repo's GearHead addon folder into the WoW Forever AddOns directory.

.DESCRIPTION
  Creates a directory junction  <WoW>\_forever_\Interface\AddOns\GearHead -> <repo>\GearHead
  so edits in the repo are picked up after /reload in game. Junctions need no admin rights.
  Safe to re-run: an existing correct junction is left alone; anything else at the target
  is reported and left untouched.

.PARAMETER WowRoot
  World of Warcraft install folder. Default: C:\Program Files (x86)\World of Warcraft

.PARAMETER Flavor
  Client folder under WowRoot. Default: _forever_

.PARAMETER Remove
  Remove the junction (only if it is a junction pointing at this repo).
#>
param(
	[string]$WowRoot = 'C:\Program Files (x86)\World of Warcraft',
	[string]$Flavor = '_forever_',
	[switch]$Remove
)

$ErrorActionPreference = 'Stop'
$source = (Resolve-Path (Join-Path $PSScriptRoot '..\GearHead')).Path
$addons = Join-Path $WowRoot "$Flavor\Interface\AddOns"
$target = Join-Path $addons 'GearHead'

if (-not (Test-Path $addons)) {
	throw "AddOns folder not found: $addons (pass -WowRoot / -Flavor)"
}

$existing = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
$isOurJunction = $existing -and $existing.LinkType -eq 'Junction' -and
	((@($existing.Target)[0]).TrimEnd('\') -ieq $source.TrimEnd('\'))

if ($Remove) {
	if ($isOurJunction) {
		# Removing a junction deletes only the link, not the repo files.
		[System.IO.Directory]::Delete($target)
		Write-Host "Removed junction $target"
	} elseif ($existing) {
		Write-Warning "$target is not a junction to $source; leaving it alone."
	} else {
		Write-Host "Nothing to remove at $target"
	}
	return
}

if ($isOurJunction) {
	Write-Host "Already linked: $target -> $source"
	return
}
if ($existing) {
	Write-Warning "$target already exists and is not a junction to this repo ($($existing.LinkType) $($existing.Target)). Move it aside and re-run."
	exit 1
}

New-Item -ItemType Junction -Path $target -Target $source | Out-Null
Write-Host "Linked: $target -> $source"
Write-Host "In game: /reload, then /gearhead test"
