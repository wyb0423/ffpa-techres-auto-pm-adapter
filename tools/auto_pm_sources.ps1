# Only the Tech & Res file family supplies new managed PMs. Unrelated additions
# in other mods must never become a new automatic production chain by accident.
function Get-AutoPmInputs {
    param(
        [string]$Game, [string]$Tech, [string]$Production, [string]$Automation,
        [string]$LoadOrderFile, [switch]$Standalone
    )
    if ([bool]$LoadOrderFile -eq [bool]$Standalone) {
        throw 'Choose -LoadOrderFile <content_load.json> or -Standalone explicitly.'
    }
    $required = @($Tech, $Production, $Automation) | ForEach-Object {
        (Get-Item -LiteralPath $_ -ErrorAction Stop).FullName
    }
    if ($Standalone) {
        $order = @($required)
    } else {
        $content = Get-Content -LiteralPath $LoadOrderFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $order = @($content.enabledMods | ForEach-Object {
            (Get-Item -LiteralPath $_.path -ErrorAction Stop).FullName
        })
        $index = @{}
        $adapter = (Get-Item -LiteralPath (Split-Path -Parent $PSScriptRoot)).FullName
        for ($i = 0; $i -lt $order.Count; $i++) {
            $root = $order[$i]
            if ($index.ContainsKey($root)) { throw "Duplicate mod directory in load order: $root" }
            $index[$root] = $i
            $metadata = Join-Path $root '.metadata/metadata.json'
            if (!(Test-Path -LiteralPath $metadata)) { throw "Missing metadata for $root" }
            $info = Get-Content -LiteralPath $metadata -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($dir in $info.game_custom_data.replace_paths) {
                $dir = $dir.Replace('\','/').Trim('/')
                if ($dir -match '^common($|/(buildings|production_method_groups|production_methods|scripted_effects|scripted_triggers)($|/))') {
                    throw "Directory replacement requires an explicit review: $root / $dir"
                }
            }
        }
        if (!$index.ContainsKey($adapter)) { throw 'This adapter checkout is not in the selected load order.' }
        foreach ($root in $required) {
            if (!$index.ContainsKey($root) -or $index[$root] -ge $index[$adapter]) {
                throw "Missing prerequisite or loaded after this adapter: $root"
            }
        }
        foreach ($root in $order) {
            if ($index[$root] -le $index[$adapter]) { continue }
            foreach ($rel in @('scripted_effects/ffpa_generated_auto_pm_effects.txt',
                'scripted_effects/ffpa_generated_auto_pm_trials.txt',
                'scripted_triggers/ffpa_generated_auto_pm_triggers.txt')) {
                if (Test-Path -LiteralPath (Join-Path $root "common/$rel")) {
                    throw "Later mod shadows generated Auto PM script: $root / $rel"
                }
            }
        }
    }

    $providers = @{}
    $files = @{}
    foreach ($root in @($Game) + $order) {
        foreach ($database in @('buildings','production_method_groups','production_methods','scripted_effects')) {
            $path = Join-Path $root "common/$database"
            if (!(Test-Path -LiteralPath $path -PathType Container)) { continue }
            $list = @(Get-ChildItem -LiteralPath $path -File -Filter '*.txt' | Sort-Object Name)
            $files[$path] = $list
            foreach ($item in $list) {
                $providers["$database/$($item.Name)"] = $item
            }
        }
    }
    $sources = [ordered]@{}
    foreach ($root in @($Game) + $required) {
        $directories = if ($root -eq $Game -or $root -eq $Tech) {
            'buildings','production_method_groups','production_methods'
        } else { 'scripted_effects' }
        foreach ($db in $directories) {
            $path = Join-Path $root "common/$db"
            if (!$files[$path]) { throw "No input files in $path" }
            $files[$path] = @(foreach ($original in $files[$path]) {
                $relative = "$db/$($original.Name)"
                $effective = $providers[$relative]
                if ($root -eq $Tech) {
                    $sources[$relative] = $effective.Directory.Parent.Parent.Name
                } elseif ($effective.FullName -ne $original.FullName) {
                    throw "Unexpected override of a game or manager source: $relative"
                }
                $effective
            })
        }
    }
    [pscustomobject]@{ Files = $files; Sources = $sources }
}

function Get-TopBlocks {
    param([string]$Path, [string]$Kind)

    $text = Get-Content -LiteralPath $Path -Raw
    $text = [regex]::Replace($text, '(?m)#.*$', '')
    $pattern = "(?m)^\s*((?:(?:INJECT|REPLACE|REPLACE_OR_CREATE):)?${Kind}_[A-Za-z0-9_-]+)\s*=\s*\{"
    foreach ($match in [regex]::Matches($text, $pattern)) {
        $open = $text.IndexOf('{', $match.Index)
        $depth = 0
        $end = $open
        for ($i = $open; $i -lt $text.Length; $i++) {
            if ($text[$i] -eq '{') { $depth++ }
            elseif ($text[$i] -eq '}') {
                $depth--
                if ($depth -eq 0) { $end = $i; break }
            }
        }
        if ($depth -ne 0) { throw "Unclosed definition $($match.Groups[1].Value) in $Path" }
        [pscustomobject]@{
            RawKey = $match.Groups[1].Value
            Key = ($match.Groups[1].Value -replace '^(INJECT|REPLACE|REPLACE_OR_CREATE):', '')
            Body = $text.Substring($open + 1, $end - $open - 1)
            Path = $Path
        }
    }
}

function Get-ListIds {
    param([string]$Body, [string]$Field, [string]$Prefix)

    $match = [regex]::Match($Body, "(?s)\b${Field}\s*=\s*\{(.*?)\}")
    if (-not $match.Success) { return @() }
    @([regex]::Matches($match.Groups[1].Value, "\b${Prefix}[A-Za-z0-9_-]+\b") | ForEach-Object Value)
}

function Read-Database {
    param($SourceMap, [string]$Directory, [string]$Kind)

    $database = [ordered]@{}
    $sourceMap.Files[$Directory] | ForEach-Object {
        Get-TopBlocks -Path $_.FullName -Kind $Kind | ForEach-Object {
            $database[$_.Key] = $_
        }
    }
    $database
}

function Apply-Operations {
    param(
        $SourceMap,
        [System.Collections.IDictionary]$Base,
        [string]$Directory,
        [string]$Kind,
        [string]$ListField,
        [string]$ListPrefix
    )

    $result = [ordered]@{}
    foreach ($key in $Base.Keys) {
        $result[$key] = [pscustomobject]@{
            Body = $Base[$key].Body
            Items = @(Get-ListIds -Body $Base[$key].Body -Field $ListField -Prefix $ListPrefix)
        }
    }

    $sourceMap.Files[$Directory] | ForEach-Object {
        Get-TopBlocks -Path $_.FullName -Kind $Kind | ForEach-Object {
            $items = @(Get-ListIds -Body $_.Body -Field $ListField -Prefix $ListPrefix)
            if ($_.RawKey -like 'INJECT:*') {
                $old = @()
                if ($result.Contains($_.Key)) { $old = @($result[$_.Key].Items) }
                $result[$_.Key] = [pscustomobject]@{
                    Body = if ($result.Contains($_.Key)) { $result[$_.Key].Body + "`n" + $_.Body } else { $_.Body }
                    Items = @($old + $items | Select-Object -Unique)
                }
            }
            else {
                $result[$_.Key] = [pscustomobject]@{ Body = $_.Body; Items = $items }
            }
        }
    }
    $result
}
