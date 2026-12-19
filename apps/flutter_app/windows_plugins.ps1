# Run after dependency resolution on Windows hosts without symlink privileges.
$ErrorActionPreference = 'Stop'
$directory = Join-Path $PSScriptRoot 'windows/flutter/ephemeral/.plugin_symlinks'
New-Item -ItemType Directory -Force -Path $directory | Out-Null
$manifest = Get-Content -Raw (Join-Path $PSScriptRoot '.flutter-plugins-dependencies') | ConvertFrom-Json
foreach ($plugin in $manifest.plugins.windows) {
    if ($plugin.name -notmatch '^[a-z0-9_]+$') { throw 'Invalid plugin name' }
    $link = Join-Path $directory $plugin.name
    if (!(Test-Path -LiteralPath $link)) {
        New-Item -ItemType Junction -Path $link -Target $plugin.path | Out-Null
    }
}
