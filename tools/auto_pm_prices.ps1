# Snapshot only the old prices that differ in the two reviewed profiles.
# Absence of pricing_v2 means the task began under the previous rules.
function Import-AutoPmPrices {
    param($Profile)
    $records = @{}
    foreach ($row in (Import-Csv -LiteralPath (Join-Path $PSScriptRoot 'auto_pm_legacy_prices.csv'))) {
        if ($row.$Profile -ne '1') { continue }
        if ($records.ContainsKey($row.Transition)) { throw "Duplicate legacy price rule: $($row.Transition)" }
        foreach ($field in 'Inputs','Outputs','PressureInputs','ReducedOutputs','Emergency') {
            $row.$field = @($row.$field -split '\+' | Where-Object { $_ })
        }
        $records[$row.Transition] = $row
    }
    $records
}

function Add-AutoPmOwnerCheck {
    param($Builder, $Depth, $Prices)
    Add-Line $Builder $Depth 'owner = {'
    foreach ($gate in ($Prices.Gate -split '\+')) {
        Add-Line $Builder ($Depth + 1) "has_variable = $gate"
    }
    Add-Line $Builder $Depth '}'
}

function Add-AutoPmPendingTerms {
    param($Builder, $Depth, $Edge, $Prices)
    if ($Edge.Direction -eq 'up') {
        if ($Edge.Automation -and -not $Edge.Transport) {
            Add-Line $Builder $Depth 'state = { zw_trigger_aaap_state_workforce_low = yes }'
        }
        if ($Edge.CheckProductivity) {
            Add-Line $Builder $Depth 'cash_reserves_ratio > ffpa_auto_pm_low_cash_reserves'
        }
        $lines = Get-PriceLines -Inputs $Prices.Inputs -Outputs $Prices.Outputs -Indent ($Depth + 1) -CheckOutput $Edge.CheckProductivity -InputThreshold 'ffpa_auto_pm_hold_input_price'
        if ($lines) {
            Add-Line $Builder $Depth 'state = {'
            foreach ($line in $lines) { [void]$Builder.Append($line + "`r`n") }
            Add-Line $Builder $Depth '}'
        }
    } else {
        Add-Line $Builder $Depth 'OR = {'
        Add-Line $Builder ($Depth + 1) 'AND = { weekly_profit <= 0 is_subsidized = no }'
        Add-Line $Builder ($Depth + 1) 'cash_reserves_ratio <= ffpa_auto_pm_low_cash_reserves'
        foreach ($good in $Prices.PressureInputs) {
            Add-Line $Builder ($Depth + 1) "state = { sg:${good} = { state_goods_pricier > ffpa_auto_pm_downgrade_input_price } }"
        }
        Add-Line $Builder $Depth '}'
        foreach ($good in $Prices.ReducedOutputs) {
            Add-Line $Builder $Depth "state = { sg:${good} = { state_goods_pricier < ffpa_auto_pm_downgrade_output_ceiling } }"
        }
    }
}

function Add-AutoPmPendingChecks {
    param($Builder, $Edge, $Old)
    $flag = "ffpa_ap_$($Edge.WorkflowKey)_pricing_v2"
    if ($Old) {
        Add-Line $Builder 7 'OR = {'
        Add-Line $Builder 8 "AND = { state = { NOT = { has_variable = $flag } }"
        Add-AutoPmOwnerCheck $Builder 9 $Old
        Add-AutoPmPendingTerms $Builder 9 $Edge $Old
        Add-Line $Builder 8 '}'
        Add-Line $Builder 8 "AND = { state = { has_variable = $flag }"
        Add-AutoPmOwnerCheck $Builder 9 $Edge
        Add-AutoPmPendingTerms $Builder 9 $Edge $Edge
        Add-Line $Builder 8 '}'
        Add-Line $Builder 7 '}'
    } else {
        Add-AutoPmPendingTerms $Builder 7 $Edge $Edge
    }
}

function Add-AutoPmEmergencyChecks {
    param($Builder, $Edge, $Old)
    $flag = "ffpa_ap_$($Edge.WorkflowKey)_pricing_v2"
    Add-Line $Builder 7 'state = { OR = {'
    if ($Old -and $Old.Emergency.Count) {
        Add-Line $Builder 8 "AND = { NOT = { has_variable = $flag } OR = {"
        foreach ($good in $Old.Emergency) {
            Add-Line $Builder 9 "sg:${good} = { state_goods_pricier > ffpa_auto_pm_emergency_input_price }"
        }
        Add-Line $Builder 8 '} }'
    }
    if ($Edge.Inputs.Count) {
        if ($Old) { Add-Line $Builder 8 "AND = { has_variable = $flag OR = {" }
        foreach ($good in $Edge.Inputs) {
            Add-Line $Builder 8 "sg:${good} = { state_goods_pricier > ffpa_auto_pm_emergency_input_price }"
        }
        if ($Old) { Add-Line $Builder 8 '} }' }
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
