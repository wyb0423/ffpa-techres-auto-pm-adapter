# State scope is required for missing buildings and cross-profile cleanup.
function Add-AutoPmFlags {
    param($Builder, $Depth, $Ids, [string[]]$Phases = @('pending','trial'), [switch]$Remove)
    foreach ($id in $Ids) {
        foreach ($phase in $Phases) {
            $flag = "ffpa_${phase}_$id"
            if ($Remove) {
                Add-Line $Builder $Depth "if = { limit = { has_variable = $flag } remove_variable = $flag }"
            } else {
                Add-Line $Builder $Depth "has_variable = $flag"
            }
        }
    }
}

function Add-AutoPmWorkflowRemoval {
    param($Builder, $Depth, $Key)
    foreach ($field in 'pending','pending_months','trial','trial_months','baseline','success_checks','failure_checks','pricing_v2') {
        $flag = "ffpa_ap_${Key}_$field"
        Add-Line $Builder $Depth "if = { limit = { has_variable = $flag } remove_variable = $flag }"
    }
}

function Add-AutoPmReconciliation {
    param($Builder, $Registry, $Active, $Profile)
    $byType = @{}
    foreach ($item in $Active) { $byType[$item.Building] += @($item) }
    $checked = "ffpa_ap_checked_v2_$Profile"
    $other = if ($Profile -eq 'standalone') { 'playset' } else { 'standalone' }
    Add-Line $Builder 0 'ffpa_reconcile_auto_pm_state = {'
    foreach ($building in ($Registry.Buildings.Keys | Sort-Object)) {
        $wk = $Registry.Buildings[$building]
        $prefix = "ffpa_ap_$wk"
        $live = @($byType[$building] | Where-Object { $_ })
        $liveIds = @($live | ForEach-Object VarKey)
        $allIds = @($Registry.ByBuilding[$building] | ForEach-Object Transition)
        $retired = @($Registry.ByBuilding[$building] | Where-Object {
            $_.Kind -ne 'production' -and $_.Direction -eq 'down'
        } | ForEach-Object Transition)
        $obsolete = @($allIds | Where-Object { $_ -notin $liveIds -and $_ -notin $retired })
        $economic = @($live | Where-Object { $_.RollbackEnabled -and $_.CheckProductivity } | ForEach-Object VarKey)

        # Scan loose markers on first contact, on profile change and in January.
        # During other months only the two parent flags are on the hot path.
        Add-Line $Builder 1 'if = {'
        Add-Line $Builder 2 'limit = { OR = {'
        Add-Line $Builder 3 "has_variable = ${prefix}_pending"
        Add-Line $Builder 3 "has_variable = ${prefix}_trial"
        Add-Line $Builder 3 'AND = {'
        Add-Line $Builder 4 "OR = { NOT = { has_variable = $checked } month = 0 }"
        Add-Line $Builder 4 'OR = {'
        foreach ($field in 'pending_months','trial_months','baseline','success_checks','failure_checks','pricing_v2') {
            Add-Line $Builder 5 "has_variable = ${prefix}_$field"
        }
        Add-AutoPmFlags $Builder 5 $allIds
        Add-Line $Builder 4 '}'
        Add-Line $Builder 3 '}'
        Add-Line $Builder 2 '} }'

        # An obsolete marker must never clear the counters of a valid task.
        if ($retired.Count) {
            Add-Line $Builder 2 'if = {'
            Add-Line $Builder 3 'limit = { OR = {'
            Add-AutoPmFlags $Builder 4 $retired
            Add-Line $Builder 3 '} }'
            Add-AutoPmFlags $Builder 3 $retired -Remove
            Add-Line $Builder 3 ('debug_log = "FFPA_PM|RETIRED_AUTOMATION_DOWN_CANCEL|{0}|current PM retained"' -f $building)
            Add-Line $Builder 2 '}'
        }
        if ($obsolete.Count) {
            Add-Line $Builder 2 'if = {'
            Add-Line $Builder 3 'limit = { OR = {'
            Add-AutoPmFlags $Builder 4 $obsolete
            Add-Line $Builder 3 '} }'
            Add-AutoPmFlags $Builder 3 $obsolete -Remove
            Add-Line $Builder 3 ('debug_log = "FFPA_PM|RETIRED_SLOT_CANCEL|{0}|{1}"' -f $wk,$building)
            Add-Line $Builder 2 '}'
        }
        if ($liveIds.Count) {
            Add-Line $Builder 2 'if = {'
            Add-Line $Builder 3 'limit = { OR = {'
            Add-Line $Builder 4 "NOT = { any_scope_building = { is_building_type = $building level >= 1 } }"
            Add-Line $Builder 4 "AND = { has_variable = ${prefix}_pending has_variable = ${prefix}_trial }"
            Add-Line $Builder 4 'NOR = {'
            foreach ($phase in 'pending','trial') {
                Add-Line $Builder 5 "AND = { has_variable = ${prefix}_$phase OR = {"
                Add-AutoPmFlags $Builder 6 $liveIds $phase
                Add-Line $Builder 5 '} }'
            }
            Add-Line $Builder 4 '}'
            Add-Line $Builder 4 'calc_true_if = {'
            Add-Line $Builder 5 'amount >= 2'
            Add-AutoPmFlags $Builder 5 $liveIds
            Add-Line $Builder 4 '}'
            if ($economic.Count) {
                Add-Line $Builder 4 "AND = { NOT = { has_variable = ${prefix}_baseline } OR = {"
                Add-AutoPmFlags $Builder 5 $economic 'trial'
                Add-Line $Builder 4 '} }'
            }
            Add-Line $Builder 3 '} }'
            Add-AutoPmFlags $Builder 3 $liveIds -Remove
        }
        $depth = if ($liveIds.Count) { 3 } else { 2 }
        Add-AutoPmWorkflowRemoval $Builder $depth $wk
        Add-Line $Builder $depth ('debug_log = "FFPA_PM|INVALID_WORKFLOW_CANCEL|{0}|{1}|current PM retained"' -f $wk,$building)
        if ($liveIds.Count) {
            Add-Line $Builder 2 '}'
            foreach ($phase in 'pending','trial') {
                $months = "${prefix}_${phase}_months"
                Add-Line $Builder 2 'else_if = {'
                Add-Line $Builder 3 "limit = { has_variable = ${prefix}_$phase NOT = { has_variable = $months } }"
                Add-Line $Builder 3 "set_variable = { name = $months value = 0 }"
                Add-Line $Builder 2 '}'
            }
        }
        Add-Line $Builder 1 '}'
    }
    Add-Line $Builder 1 "if = { limit = { has_variable = ffpa_ap_checked_v2_$other } remove_variable = ffpa_ap_checked_v2_$other }"
    Add-Line $Builder 1 "if = { limit = { NOT = { has_variable = $checked } } set_variable = $checked }"
    Add-Line $Builder 0 '}'
    Add-Line $Builder 0
}
