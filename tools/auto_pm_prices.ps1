function Get-Goods {
    param([string]$Body, [string]$Direction)
    @([regex]::Matches($Body, "\bgoods_${Direction}_([A-Za-z0-9_]+)_add\s*=") | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
}

function Get-GoodsAmounts {
    param([string]$Body, [string]$Direction)

    $amounts = [ordered]@{}
    $pattern = "\bgoods_${Direction}_([A-Za-z0-9_]+)_add\s*=\s*(-?[0-9]+(?:\.[0-9]+)?)"
    foreach ($match in [regex]::Matches($Body, $pattern)) {
        $good = $match.Groups[1].Value
        $amount = [decimal]::Parse($match.Groups[2].Value, [Globalization.CultureInfo]::InvariantCulture)
        if (-not $amounts.Contains($good)) { $amounts[$good] = [decimal]0 }
        $amounts[$good] += $amount
    }
    $amounts
}

function Get-IncreasedGoods {
    param(
        [System.Collections.IDictionary]$Source,
        [System.Collections.IDictionary]$Target
    )

    $goods = [System.Collections.Generic.List[string]]::new()
    foreach ($good in @($Source.Keys + $Target.Keys | Select-Object -Unique)) {
        $sourceAmount = if ($Source.Contains($good)) { [decimal]$Source[$good] } else { [decimal]0 }
        $targetAmount = if ($Target.Contains($good)) { [decimal]$Target[$good] } else { [decimal]0 }
        if ($targetAmount -gt $sourceAmount) { $goods.Add($good) }
    }
    @($goods)
}

function Get-PriceLines {
    param(
        [string[]]$Inputs,
        [string[]]$Outputs,
        [int]$Indent,
        [bool]$CheckOutput = $true,
        [string]$InputThreshold = 'ffpa_auto_pm_upgrade_input_price'
    )
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($good in $Inputs) {
        $lines.Add(("`t" * $Indent) + "sg:${good} = { state_goods_pricier < $InputThreshold }")
    }
    if ($CheckOutput -and $Outputs.Count -eq 1) {
        $lines.Add(("`t" * $Indent) + "sg:$($Outputs[0]) = { state_goods_pricier > ffpa_auto_pm_output_price_floor }")
    }
    elseif ($CheckOutput -and $Outputs.Count -gt 1) {
        $lines.Add(("`t" * $Indent) + 'OR = {')
        foreach ($good in $Outputs) {
            $lines.Add(("`t" * ($Indent + 1)) + "sg:${good} = { state_goods_pricier > ffpa_auto_pm_output_price_floor }")
        }
        $lines.Add(("`t" * $Indent) + '}')
    }
    $lines
}

function Add-AutoPmOwnerCheck {
    param($Builder, $Depth, $Edge, [switch]$Selecting)
    Add-Line $Builder $Depth 'owner = {'
    foreach ($gate in ($Edge.Gate -split '\+')) {
        Add-Line $Builder ($Depth + 1) "has_variable = $gate"
    }
    if ($Selecting -and $Edge.ExclusionGate) {
        Add-Line $Builder ($Depth + 1) "NOT = { has_variable = $($Edge.ExclusionGate) }"
    }
    Add-Line $Builder $Depth '}'
}

function Add-AutoPmPriceConditions {
    param($Builder, $Depth, $Edge, [string]$InputThreshold = 'ffpa_auto_pm_upgrade_input_price')
    if ($Edge.Direction -eq 'up') {
        if ($Edge.Automation -and -not $Edge.Transport) {
            Add-Line $Builder $Depth 'state = { zw_trigger_aaap_state_workforce_low = yes }'
        }
        if ($Edge.CheckProductivity) {
            Add-Line $Builder $Depth 'cash_reserves_ratio > ffpa_auto_pm_low_cash_reserves'
        }
        $lines = Get-PriceLines -Inputs $Edge.Inputs -Outputs $Edge.Outputs -Indent ($Depth + 1) -CheckOutput $Edge.CheckProductivity -InputThreshold $InputThreshold
        if ($lines) {
            Add-Line $Builder $Depth 'state = {'
            foreach ($line in $lines) { [void]$Builder.Append($line + "`r`n") }
            Add-Line $Builder $Depth '}'
        }
    } else {
        Add-Line $Builder $Depth 'OR = {'
        Add-Line $Builder ($Depth + 1) 'AND = { weekly_profit <= 0 is_subsidized = no }'
        Add-Line $Builder ($Depth + 1) 'cash_reserves_ratio <= ffpa_auto_pm_low_cash_reserves'
        foreach ($good in $Edge.PressureInputs) {
            Add-Line $Builder ($Depth + 1) "state = { sg:${good} = { state_goods_pricier > ffpa_auto_pm_downgrade_input_price } }"
        }
        Add-Line $Builder $Depth '}'
        foreach ($good in $Edge.ReducedOutputs) {
            Add-Line $Builder $Depth "state = { sg:${good} = { state_goods_pricier < ffpa_auto_pm_downgrade_output_ceiling } }"
        }
    }
}

function Add-AutoPmEmergencyChecks {
    param($Builder, $Edge)
    Add-Line $Builder 7 'state = { OR = {'
    foreach ($good in $Edge.Inputs) {
        Add-Line $Builder 8 "sg:${good} = { state_goods_pricier > ffpa_auto_pm_emergency_input_price }"
    }
    Add-Line $Builder 7 '} }'
}

# A PM may keep its ID while changing its goods, gate or observation policy.
# Compare by ID, not by discovery order. Audit changes before versioning rules.
function Assert-AutoPmPrices {
    param($Transitions, $Profile)
    $expected = @{
        playset = 'a041bac302d2d0735b3b91fe314490f4053c3c5584a6076201c7a518367dd7ef'
        standalone = '1f65a124e31c96790855f9dc480c3238be8ca98e8f87e7ba6230266f80721c44'
    }
    $rules = foreach ($t in ($Transitions | Sort-Object VarKey)) {
        @($t.VarKey, $t.Gate, $t.ExclusionGate, $t.CheckProductivity, $t.Observation,
          ($t.Inputs -join '+'), ($t.Outputs -join '+'), ($t.PressureInputs -join '+'),
          ($t.ReducedOutputs -join '+')) -join '|'
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes(($rules -join "`n"))
        $digest = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '')
    } finally { $sha.Dispose() }
    if ($digest -ne $expected[$Profile]) {
        throw "Unreviewed $Profile PM rules ($digest). Compare goods and gates with the released branches before updating the price policy."
    }
}
