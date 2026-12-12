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
