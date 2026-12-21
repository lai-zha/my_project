#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$InstallPath = 'D:\QifuStandard',
    [string]$BaselinePath,
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$install = (Get-Item -LiteralPath $InstallPath).FullName
$resources = Join-Path $install 'resources'
$desktop = Join-Path $resources 'app.asar.unpacked\dist'
$python = Join-Path $resources 'python\python.exe'
$node = Join-Path $resources 'node\node.exe'
$stamp = Get-Content -Raw -LiteralPath (Join-Path $resources 'install-stamp.json') | ConvertFrom-Json
$build = Get-Content -Raw -LiteralPath (Join-Path $desktop 'hermes-build.json') | ConvertFrom-Json
$electron = (Get-Content -Raw -LiteralPath (Join-Path $install 'version')).Trim()
$app = Get-Item -LiteralPath (Join-Path $install 'QifuStandard.exe')

$files = @(
    'QifuStandard.exe', 'version', 'resources\app.asar',
    'resources\install-stamp.json', 'resources\qifu_import.py',
    'resources\qifu-seed\config.yaml', 'resources\qifu-seed\ui-preferences.json',
    'resources\qifu-seed\desktop-plugins\dsh-qifu-theme\plugin.js',
    'resources\app.asar.unpacked\dist\index.html',
    'resources\app.asar.unpacked\dist\electron-main.mjs',
    'resources\app.asar.unpacked\dist\electron-preload.js',
    'resources\app.asar.unpacked\dist\hermes-build.json',
    'resources\app.asar.unpacked\dist\renderer-manifest.json',
    'resources\runtime\run_agent.py', 'resources\runtime\hermes_state.py',
    'resources\runtime\hermes_cli\main.py', 'resources\runtime\tools\skills_guard.py',
    'resources\runtime\uv.lock', 'resources\node\node.exe',
    'resources\python\python.exe'
)

$desktopFiles = Get-ChildItem -LiteralPath $desktop -File -Filter 'electron-chunk-main-*.mjs'
$rendererFiles = Get-ChildItem -LiteralPath (Join-Path $desktop 'assets') -File -Filter '*.js' |
    Where-Object Name -Match '^(index|main|browser-transport|settings-general|cron|projects|artifacts|sdk|preview-file|workspace)-'
$files += @($desktopFiles) + @($rendererFiles) | ForEach-Object {
    $_.FullName.Substring($install.TrimEnd('\').Length + 1)
}

$fingerprints = [ordered]@{}
foreach ($file in $files | Sort-Object -Unique) {
    $path = Join-Path $install $file
    $fingerprints[$file] = if (Test-Path -LiteralPath $path -PathType Leaf) {
        (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    }
}

$checks = [Collections.Generic.List[object]]::new()
function Invoke-Check([string]$Name, [scriptblock]$Action) {
    try {
        $checks.Add([pscustomobject]@{ name = $Name; passed = $true; detail = (& $Action) })
    } catch {
        $checks.Add([pscustomobject]@{ name = $Name; passed = $false; detail = $_.Exception.Message })
    }
}

Invoke-Check 'Desktop build and key files' {
    $missing = @($files | Where-Object { !$fingerprints[$_] })
    if ($missing.Count) { throw ('Missing files: ' + ($missing -join ', ')) }
    if (!$stamp.displayVersion -or !$stamp.commit -or !$build.outputHash) {
        throw 'Missing release version, source commit, or build hash.'
    }
    "$($stamp.displayVersion), Electron $electron, $($fingerprints.Count) files fingerprinted"
}

Invoke-Check 'Bundled Node.js' {
    $version = & $node --version
    if ($LASTEXITCODE -ne 0 -or $version -notmatch '^v\d+\.\d+\.\d+$') {
        throw 'Node.js did not report a valid version.'
    }
    if ($build.node -and $version.TrimStart('v') -ne $build.node) {
        throw "Node.js $version differs from build metadata ($($build.node))."
    }
    $version
}

Invoke-Check 'Bundled Python and SQLite' {
    $probe = @'
import sqlite3
import sys

with sqlite3.connect(':memory:') as db:
    db.execute('create table check_rows (id integer)')
    db.execute('insert into check_rows values (1)')
    db.commit()
    db.execute('insert into check_rows values (2)')
    db.rollback()
    if db.execute('select id from check_rows').fetchall() != [(1,)]:
        raise RuntimeError('SQLite rollback check failed')

print(f'Python {sys.version.split()[0]}, SQLite {sqlite3.sqlite_version}, rollback verified')
'@
    $result = $probe | & $python -I -B -
    if ($LASTEXITCODE -ne 0) { throw 'Python/SQLite probe failed.' }
    $result
}

Invoke-Check 'Skill import into a temporary profile' {
    $probe = @'
from pathlib import Path
import runpy
import sys
import tempfile
import zipfile

resources = Path(sys.argv[1])
sys.path.insert(0, str(resources / 'runtime'))
install_skill = runpy.run_path(str(resources / 'qifu_import.py'))['install']

temp_root = Path(tempfile.gettempdir()).resolve()
with tempfile.TemporaryDirectory(prefix='qifu-baseline-', dir=temp_root) as fixture:
    root = Path(fixture).resolve()
    if root.parent != temp_root or not root.name.startswith('qifu-baseline-'):
        raise RuntimeError('Unexpected fixture directory')
    home = root / 'home'
    source = root / 'fixture'
    home.mkdir()
    source.mkdir()
    name = 'qifu-baseline-fixture'
    body = f'---\nname: {name}\ndescription: Format headings.\n---\n\n# Format headings\n'
    doc = source / 'SKILL.md'
    doc.write_bytes(body.encode('utf-8'))
    added = install_skill(home, 'default', 'folder', source)
    expected = {'added': [name], 'skipped': [], 'failed': []}
    if added != expected:
        raise RuntimeError(f'Unexpected first import: {added!r}')
    installed = home / 'skills' / name / 'SKILL.md'
    if installed.read_bytes() != body.encode('utf-8'):
        raise RuntimeError('Folder import changed the skill document')

    doc.write_bytes((body + '\nUse sentence case.\n').encode('utf-8'))
    duplicate = install_skill(home, 'default', 'folder', source)
    if duplicate != {'added': [], 'skipped': [name], 'failed': []}:
        raise RuntimeError(f'Unexpected duplicate import: {duplicate!r}')
    if installed.read_bytes() != body.encode('utf-8'):
        raise RuntimeError('Duplicate import overwrote the existing skill')

    profile = home / 'profiles' / 'fixture'
    profile.mkdir(parents=True)
    archive = root / 'fixture.zip'
    with zipfile.ZipFile(archive, 'w') as file:
        file.writestr('SKILL.md', body)
    imported = install_skill(home, 'fixture', 'zip', archive)
    if imported != expected or (profile / 'skills' / name / 'SKILL.md').read_bytes() != body.encode('utf-8'):
        raise RuntimeError(f'ZIP import into a separate profile failed: {imported!r}')

print('Folder import, duplicate preservation, and ZIP import into a separate profile verified')
'@
    $result = $probe | & $python -I -B - $resources 2>&1
    if ($LASTEXITCODE -ne 0) { throw (($result | Out-String).Trim()) }
    $result
}

if ($BaselinePath) {
    Invoke-Check 'Match recorded baseline' {
        $baseline = Get-Content -Raw -LiteralPath $BaselinePath | ConvertFrom-Json
        $oldFiles = @($baseline.sha256.PSObject.Properties)
        if ($baseline.schemaVersion -ne 1 -or !$oldFiles.Count) {
            throw 'Baseline has an invalid schema or no fingerprints.'
        }
        $changed = @($oldFiles | Where-Object { $fingerprints[$_.Name] -ne $_.Value } | ForEach-Object Name)
        $extra = @($fingerprints.Keys | Where-Object { $_ -notin $oldFiles.Name })
        if ($changed.Count -or $extra.Count) {
            throw ('Changed or missing: ' + ($changed -join ', ') + '. New: ' + ($extra -join ', '))
        }
        "$($oldFiles.Count) fingerprints match $($baseline.release.displayVersion)"
    }
}

$report = [ordered]@{
    schemaVersion = 1
    recordedAtUtc = [DateTime]::UtcNow.ToString('o')
    release = [ordered]@{
        productVersion = $app.VersionInfo.ProductVersion
        displayVersion = $stamp.displayVersion
        sourceCommit = $stamp.commit
        buildHasLocalChanges = $stamp.dirty
        builtAt = $stamp.builtAt
        distributionSource = $stamp.source
        updateMechanism = $stamp.updateMechanism
        desktopBuildHash = $build.outputHash
    }
    checks = @($checks.ToArray())
    sha256 = $fingerprints
}

if ($ReportPath) {
    $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $ReportPath -Encoding UTF8
}
$checks | Format-Table name, passed, detail -Wrap -AutoSize
if ($checks.Where({ !$_.passed }).Count) { exit 1 }
