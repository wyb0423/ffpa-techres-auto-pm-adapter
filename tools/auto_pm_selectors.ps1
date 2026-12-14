function Add-OrderedBuildingGuard {
    param(
        [string]$Body,
        [string]$Guard
    )

    # Upstream Auto-Apply PM effects select the building instance through their
    # first ordered_scope_building/limit block. Keep the authored decision tree
    # intact for unadapted instances, while the generated bidirectional manager
    # becomes the sole authority for every production chain it fully covers.
    $orderedLimit = [regex]::new('(?s)\bordered_scope_building\s*=\s*\{\s*limit\s*=\s*\{')
    $match = $orderedLimit.Match($Body)
    if (-not $match.Success) {
        throw "Could not find ordered_scope_building limit while adding guard $Guard"
    }

    $insertAt = $match.Index + $match.Length
    $Body.Insert($insertAt, "`r`n`t`t`tNOT = { $Guard = yes }")
}

# Keep the eligibility trigger and the actual selection in lockstep.
function Add-AutoPmEligibility {
    param($Builder, $Transition)
    $workflowKey = $Transition.WorkflowKey
    $building = $Transition.Building
    Add-AutoPmOwnerCheck $Builder 3 $Transition -Selecting
    Add-Line $Builder 3 'state = {'
    Add-Line $Builder 4 "NOT = { has_variable = ffpa_ap_${workflowKey}_pending }"
    Add-Line $Builder 4 "NOT = { has_variable = ffpa_ap_${workflowKey}_trial }"
    Add-Line $Builder 4 "NOT = { has_variable = ffpa_ap_${workflowKey}_manual_lock }"
    Add-Line $Builder 4 "NOT = { has_variable = ffpa_ap_${workflowKey}_$($Transition.GroupKey)_cooldown }"
    Add-Line $Builder 4 "NOT = { has_variable = ffpa_ap_${workflowKey}_$($Transition.GroupKey)_osc_lock }"
    Add-Line $Builder 3 '}'
    Add-Line $Builder 3 "has_active_production_method = $($Transition.Previous)"
    Add-Line $Builder 3 'state = {'
    Add-Line $Builder 4 'can_activate_production_method = {'
    Add-Line $Builder 5 "building_type = $building"
    Add-Line $Builder 5 "production_method = $($Transition.Candidate)"
    Add-Line $Builder 4 '}'
    Add-Line $Builder 3 '}'
    Add-AutoPmPriceConditions $Builder 3 $Transition
}

function New-AutoPmSelectors {
    param($managedBuildings, $byBuilding, $buildingWorkflowKeys, $activeTransitions,
          $autoPmEffects, $newBuildingCategories, $productionBuildings,
          $autoAutomationEffectBodies, $autoPmEffectBodies)

    # Per-building transition selectors.
    $effects = [System.Text.StringBuilder]::new()
    Add-Line $effects 0 '# Generated from the installed Victoria 3 and Tech & Res databases.'
    Add-Line $effects 0 '# Do not edit manually; regenerate with tools/generate_ffpa_auto_pm_compat.ps1.'
    Add-Line $effects 0

    foreach ($building in $managedBuildings) {
        $workflowKey = $buildingWorkflowKeys[$building]
        $pendingVar = "ffpa_ap_${workflowKey}_pending"
        $pendingMonthsVar = "ffpa_ap_${workflowKey}_pending_months"
        foreach ($mode in @('production', 'automation')) {
            $modeTransitions = @($byBuilding[$building] | Where-Object { $_.Automation -eq ($mode -eq 'automation') })
            $modeTransitions = @($modeTransitions | Sort-Object @{ Expression = { if ($_.Direction -eq 'down') { 0 } else { 1 } } }, Priority)
            if ($modeTransitions.Count -eq 0) { continue }

            Add-Line $effects 0 "ffpa_try_${building}_${mode}_transition = {"
            $branch = 'if'
            foreach ($transition in $modeTransitions) {
                Add-Line $effects 1 "$branch = {"
                Add-Line $effects 2 'limit = {'
                Add-AutoPmEligibility $effects $transition
                Add-Line $effects 2 '}'
                Add-Line $effects 2 'state = {'
                Add-Line $effects 3 "set_variable = $pendingVar"
                Add-Line $effects 3 "set_variable = { name = $pendingMonthsVar value = 0 }"
                Add-Line $effects 3 "set_variable = ffpa_pending_$($transition.VarKey)"
                Add-Line $effects 2 '}'
                # The railway candidate message resolved to unrelated localization in 1.15.3.
                $tracePrefix = if ($transition.VarKey -eq 't0388') { 'trace ' } else { '' }
                Add-Line $effects 2 ('debug_log = "{6}FFPA_PM|{0}_CANDIDATE|{1}|{2}|{3}|{4}->{5}"' -f $transition.Direction.ToUpperInvariant(), $transition.VarKey, $building, $transition.Pmg, $transition.Previous, $transition.Candidate, $tracePrefix)
                Add-Line $effects 1 '}'
                $branch = 'else_if'
            }
            Add-Line $effects 0 '}'
            Add-Line $effects 0
        }
    }

    # Country entry points for new buildings and extension calls for existing handlers.
    Add-Line $effects 0 'ffpa_process_new_techres_buildings = {'
    $newBuildingCategoryBuckets = [ordered]@{}
    $categoryIndex = 0
    foreach ($category in ($newBuildingCategories.Values | Sort-Object -Unique)) {
        $newBuildingCategoryBuckets[$category] = $categoryIndex % 6
        $categoryIndex++
    }
    foreach ($building in ($newBuildingCategories.Keys | Where-Object { $productionBuildings.Contains($_) })) {
        $category = $newBuildingCategories[$building]
        $monthA = $newBuildingCategoryBuckets[$category]
        $monthB = $monthA + 6
        Add-Line $effects 1 'if = {'
        Add-Line $effects 2 'limit = {'
        Add-Line $effects 3 "has_variable = $category"
        Add-Line $effects 3 "NOT = { has_variable = ffpa_auto_pm_exclude_${building} }"
        Add-Line $effects 3 'OR = {'
        Add-Line $effects 4 'has_variable = zw_var_auto_pm_higher_frequency'
        Add-Line $effects 4 "month = $monthA"
        Add-Line $effects 4 "month = $monthB"
        Add-Line $effects 3 '}'
        Add-Line $effects 2 '}'
        Add-Line $effects 2 'ordered_scope_building = {'
        Add-Line $effects 3 "limit = { is_building_type = $building level >= 1 ffpa_can_${building}_production_transition = yes }"
        Add-Line $effects 3 'order_by = { subtract = level }'
        Add-Line $effects 3 'min = 0'
        Add-Line $effects 3 'max = { value = scope:ffpa_scope_auto_pm_num }'
        Add-Line $effects 3 'check_range_bounds = no'
        Add-Line $effects 3 "ffpa_try_${building}_production_transition = yes"
        Add-Line $effects 2 '}'
        Add-Line $effects 1 '}'
    }
    Add-Line $effects 0 '}'
    Add-Line $effects 0

    foreach ($building in ($productionBuildings | Sort-Object)) {
        if ($newBuildingCategories.Contains($building)) { continue }
        $effectName = $autoPmEffects[$building]
        if (-not $effectName) { continue }
        $workflowKey = $buildingWorkflowKeys[$building]
        $guardName = "ffpa_auto_pm_upstream_guard_${workflowKey}"
        $guardedBody = Add-OrderedBuildingGuard -Body $autoPmEffectBodies[$effectName] -Guard $guardName
        Add-Line $effects 0 "REPLACE:${effectName} = {"
        foreach ($sourceLine in ($guardedBody.Trim() -split "`r?`n")) {
            Add-Line $effects 1 $sourceLine
        }
        Add-Line $effects 1 'if = {'
        Add-Line $effects 2 'limit = { NOT = { has_variable = ffpa_pm_upstream_scan_logged } }'
        Add-Line $effects 2 'debug_log = "FFPA_PM|UPSTREAM_PRODUCTION_SCAN|Auto-Apply PMs scheduler reached adapter"'
        Add-Line $effects 2 'set_variable = { name = ffpa_pm_upstream_scan_logged value = 1 months = 1 }'
        Add-Line $effects 1 '}'
        Add-Line $effects 1 'ordered_scope_building = {'
        Add-Line $effects 2 "limit = { is_building_type = $building level >= 1 ffpa_can_${building}_production_transition = yes }"
        Add-Line $effects 2 'order_by = { subtract = level }'
        Add-Line $effects 2 'min = 0'
        Add-Line $effects 2 'max = { value = scope:zw_scope_auto_pm_num }'
        Add-Line $effects 2 'check_range_bounds = no'
        Add-Line $effects 2 'if = {'
        Add-Line $effects 3 "limit = { $guardName = yes owner = { NOT = { has_variable = ffpa_pm_production_guard_logged } } }"
        Add-Line $effects 3 ('debug_log = "FFPA_PM|PRODUCTION_GUARD|{0}|upstream handler delegated this bidirectionally managed instance"' -f $building)
        Add-Line $effects 3 'owner = { set_variable = { name = ffpa_pm_production_guard_logged value = 1 months = 1 } }'
        Add-Line $effects 2 '}'
        Add-Line $effects 2 "ffpa_try_${building}_production_transition = yes"
        Add-Line $effects 1 '}'
        Add-Line $effects 0 '}'
        Add-Line $effects 0
    }

    # State entry points used by the Auto-Apply Automation PMs wrapper and by the
    # compatibility journal (the latter also reaches new buildings without railways).
    Add-Line $effects 0 'ffpa_process_state_techres_automation = {'
    Add-Line $effects 1 'ordered_scope_building = {'
    Add-Line $effects 2 'limit = {'
    Add-Line $effects 3 'level >= 1'
    Add-Line $effects 3 'OR = {'
    foreach ($building in ($activeTransitions | Where-Object { $_.Automation -and -not $_.Transport } | Select-Object -ExpandProperty Building -Unique | Sort-Object)) {
        Add-Line $effects 4 "AND = { is_building_type = $building ffpa_can_${building}_automation_transition = yes }"
    }
    Add-Line $effects 3 '}'
    Add-Line $effects 2 '}'
    Add-Line $effects 2 'order_by = { subtract = level }'
    Add-Line $effects 2 'min = 0'
    Add-Line $effects 2 'max = 1'
    Add-Line $effects 2 'check_range_bounds = no'
    foreach ($building in ($activeTransitions | Where-Object { $_.Automation -and -not $_.Transport } | Select-Object -ExpandProperty Building -Unique | Sort-Object)) {
        Add-Line $effects 2 "if = { limit = { is_building_type = $building } ffpa_try_${building}_automation_transition = yes }"
    }
    Add-Line $effects 1 '}'
    Add-Line $effects 0 '}'
    Add-Line $effects 0

    Add-Line $effects 0 'ffpa_process_state_techres_transportation = {'
    Add-Line $effects 1 'ordered_scope_building = {'
    Add-Line $effects 2 'limit = {'
    Add-Line $effects 3 'level >= 1'
    Add-Line $effects 3 'OR = {'
    foreach ($building in ($activeTransitions | Where-Object { $_.Automation -and $_.Transport } | Select-Object -ExpandProperty Building -Unique | Sort-Object)) {
        Add-Line $effects 4 "AND = { is_building_type = $building ffpa_can_${building}_automation_transition = yes }"
    }
    Add-Line $effects 3 '}'
    Add-Line $effects 2 '}'
    Add-Line $effects 2 'order_by = { subtract = level }'
    Add-Line $effects 2 'min = 0'
    Add-Line $effects 2 'max = 1'
    Add-Line $effects 2 'check_range_bounds = no'
    foreach ($building in ($activeTransitions | Where-Object { $_.Automation -and $_.Transport } | Select-Object -ExpandProperty Building -Unique | Sort-Object)) {
        Add-Line $effects 2 "if = { limit = { is_building_type = $building } ffpa_try_${building}_automation_transition = yes }"
    }
    Add-Line $effects 1 '}'
    Add-Line $effects 0 '}'
    Add-Line $effects 0

    $guardedAutomationBody = Add-OrderedBuildingGuard `
        -Body $autoAutomationEffectBodies['zw_effect_change_state_pm_automation'] `
        -Guard 'ffpa_auto_pm_upstream_automation_guard'
    Add-Line $effects 0 'REPLACE:zw_effect_change_state_pm_automation = {'
    foreach ($sourceLine in ($guardedAutomationBody.Trim() -split "`r?`n")) {
        Add-Line $effects 1 $sourceLine
    }
    Add-Line $effects 1 'owner = {'
    Add-Line $effects 2 'if = {'
    Add-Line $effects 3 'limit = { NOT = { has_variable = ffpa_pm_automation_scan_logged } }'
    Add-Line $effects 3 'debug_log = "FFPA_PM|UPSTREAM_AUTOMATION_SCAN|Auto-Apply Automation PMs scheduler reached adapter"'
    Add-Line $effects 3 'set_variable = { name = ffpa_pm_automation_scan_logged value = 1 months = 1 }'
    Add-Line $effects 2 '}'
    Add-Line $effects 1 '}'
    Add-Line $effects 1 'if = {'
    Add-Line $effects 2 'limit = {'
    Add-Line $effects 3 'any_scope_building = { ffpa_auto_pm_upstream_automation_guard = yes }'
    Add-Line $effects 3 'owner = { NOT = { has_variable = ffpa_pm_automation_guard_logged } }'
    Add-Line $effects 2 '}'
    Add-Line $effects 2 'debug_log = "FFPA_PM|AUTOMATION_GUARD|upstream automation handler delegated upgrade-only managed instances"'
    Add-Line $effects 2 'owner = { set_variable = { name = ffpa_pm_automation_guard_logged value = 1 months = 1 } }'
    Add-Line $effects 1 '}'
    Add-Line $effects 1 'ffpa_process_state_techres_automation = yes'
    Add-Line $effects 0 '}'
    Add-Line $effects 0

    $guardedTransportationBody = Add-OrderedBuildingGuard `
        -Body $autoAutomationEffectBodies['zw_effect_change_state_pm_transportation'] `
        -Guard 'ffpa_auto_pm_upstream_transport_guard'
    Add-Line $effects 0 'REPLACE:zw_effect_change_state_pm_transportation = {'
    foreach ($sourceLine in ($guardedTransportationBody.Trim() -split "`r?`n")) {
        Add-Line $effects 1 $sourceLine
    }
    Add-Line $effects 1 'owner = {'
    Add-Line $effects 2 'if = {'
    Add-Line $effects 3 'limit = { NOT = { has_variable = ffpa_pm_transport_scan_logged } }'
    Add-Line $effects 3 'debug_log = "FFPA_PM|UPSTREAM_TRANSPORT_SCAN|Auto-Apply Automation PMs transportation scheduler reached adapter"'
    Add-Line $effects 3 'set_variable = { name = ffpa_pm_transport_scan_logged value = 1 months = 1 }'
    Add-Line $effects 2 '}'
    Add-Line $effects 1 '}'
    Add-Line $effects 1 'if = {'
    Add-Line $effects 2 'limit = {'
    Add-Line $effects 3 'any_scope_building = { ffpa_auto_pm_upstream_transport_guard = yes }'
    Add-Line $effects 3 'owner = { NOT = { has_variable = ffpa_pm_transport_guard_logged } }'
    Add-Line $effects 2 '}'
    Add-Line $effects 2 'debug_log = "FFPA_PM|TRANSPORT_GUARD|upstream transportation handler delegated upgrade-only managed instances"'
    Add-Line $effects 2 'owner = { set_variable = { name = ffpa_pm_transport_guard_logged value = 1 months = 1 } }'
    Add-Line $effects 1 '}'
    Add-Line $effects 1 'ffpa_process_state_techres_transportation = yes'
    Add-Line $effects 0 '}'
    Add-Line $effects 0
    $effects.ToString()
}

function New-AutoPmTriggers {
    param($managedBuildings, $byBuilding, $buildingWorkflowKeys, $activeTransitions,
          $autoPmEffects, $newBuildingCategories, $productionBuildings,
          $productivityThresholds)

    $productivityTriggers = [System.Text.StringBuilder]::new()
    Add-Line $productivityTriggers 0 '# Generated production-manager compatibility and productivity triggers.'

    # Eligibility triggers let ordered selections retain the upstream one/three
    # building budget without repeatedly spending it on an ineligible no-op.
    foreach ($building in $managedBuildings) {
        foreach ($mode in @('production', 'automation')) {
            $modeTransitions = @($byBuilding[$building] | Where-Object { $_.Automation -eq ($mode -eq 'automation') })
            if ($modeTransitions.Count -eq 0) { continue }

            Add-Line $productivityTriggers 0 "ffpa_can_${building}_${mode}_transition = {"
            Add-Line $productivityTriggers 1 'OR = {'
            foreach ($transition in $modeTransitions) {
                Add-Line $productivityTriggers 2 'AND = {'
                Add-AutoPmEligibility $productivityTriggers $transition
                Add-Line $productivityTriggers 2 '}'
            }
            Add-Line $productivityTriggers 1 '}'
            Add-Line $productivityTriggers 0 '}'
            Add-Line $productivityTriggers 0
        }
    }

    # The upstream production manager only knows its original PM lists. For an
    # adapted building type the generated manager covers the complete relevant PM
    # chains, so guarded instances stay under one authority in both directions.
    # The guard is inserted into the upstream ordered selection; its replacement
    # then applies the same one/three-instance budget to our eligible instances.
    foreach ($building in ($productionBuildings | Sort-Object)) {
        if ($newBuildingCategories.Contains($building)) { continue }
        if (-not $autoPmEffects[$building]) { continue }

        $workflowKey = $buildingWorkflowKeys[$building]
        $managedMethods = @($activeTransitions |
            Where-Object { $_.Building -eq $building -and -not $_.Automation } |
            ForEach-Object { $_.Previous; $_.Candidate } |
            Sort-Object -Unique)
        if ($managedMethods.Count -eq 0) { continue }

        Add-Line $productivityTriggers 0 "ffpa_auto_pm_upstream_guard_${workflowKey} = {"
        Add-Line $productivityTriggers 1 'OR = {'
        Add-Line $productivityTriggers 2 'state = {'
        Add-Line $productivityTriggers 3 'OR = {'
        Add-Line $productivityTriggers 4 "has_variable = ffpa_ap_${workflowKey}_pending"
        Add-Line $productivityTriggers 4 "has_variable = ffpa_ap_${workflowKey}_trial"
        Add-Line $productivityTriggers 3 '}'
        Add-Line $productivityTriggers 2 '}'
        foreach ($method in $managedMethods) {
            Add-Line $productivityTriggers 2 "has_active_production_method = $method"
        }
        Add-Line $productivityTriggers 1 '}'
        Add-Line $productivityTriggers 0 '}'
        Add-Line $productivityTriggers 0
    }

    # The upstream automation mod selects at most one building from a state and then
    # applies a decision tree that only knows its bundled methods.  Excluding guarded
    # instances in the ordered selection preserves that one-building budget for an
    # unguarded instance and prevents a new Tech & Res automation/transport method
    # from being replaced by an older method on the next scan.
    foreach ($guardMode in @(
        [pscustomobject]@{ Name = 'automation'; Transport = $false },
        [pscustomobject]@{ Name = 'transport'; Transport = $true }
    )) {
        $modeTransitions = @($activeTransitions | Where-Object {
            $_.Automation -and $_.Transport -eq $guardMode.Transport
        })
        Add-Line $productivityTriggers 0 "ffpa_auto_pm_upstream_$($guardMode.Name)_guard = {"
        Add-Line $productivityTriggers 1 'OR = {'
        foreach ($building in ($modeTransitions.Building | Sort-Object -Unique)) {
            $workflowKey = $buildingWorkflowKeys[$building]
            $managedMethods = @($modeTransitions |
                Where-Object Building -eq $building |
                ForEach-Object { $_.Previous; $_.Candidate } |
                Sort-Object -Unique)
            Add-Line $productivityTriggers 2 'AND = {'
            Add-Line $productivityTriggers 3 "is_building_type = $building"
            Add-Line $productivityTriggers 3 'OR = {'
            Add-Line $productivityTriggers 4 'state = {'
            Add-Line $productivityTriggers 5 'OR = {'
            Add-Line $productivityTriggers 6 "has_variable = ffpa_ap_${workflowKey}_pending"
            Add-Line $productivityTriggers 6 "has_variable = ffpa_ap_${workflowKey}_trial"
            Add-Line $productivityTriggers 5 '}'
            Add-Line $productivityTriggers 4 '}'
            foreach ($method in $managedMethods) {
                Add-Line $productivityTriggers 4 "has_active_production_method = $method"
            }
            Add-Line $productivityTriggers 3 '}'
            Add-Line $productivityTriggers 2 '}'
        }
        Add-Line $productivityTriggers 1 '}'
        Add-Line $productivityTriggers 0 '}'
        Add-Line $productivityTriggers 0
    }

    Add-Line $productivityTriggers 0 'ffpa_auto_pm_productivity_improved = {'
    Add-Line $productivityTriggers 1 'OR = {'
    for ($bandIndex = 0; $bandIndex -lt ($productivityThresholds.Count + 1); $bandIndex++) {
        $requiredThresholdValue = if ($bandIndex -eq 0) { [decimal]0 } else { $productivityThresholds[$bandIndex - 1] }
        $requiredThreshold = $requiredThresholdValue.ToString('0.####', [Globalization.CultureInfo]::InvariantCulture)
        Add-Line $productivityTriggers 2 'AND = {'
        Add-Line $productivityTriggers 3 "state = { var:`$BASELINE_VAR`$ = $bandIndex }"
        Add-Line $productivityTriggers 3 "earnings >= $requiredThreshold"
        Add-Line $productivityTriggers 2 '}'
    }
    Add-Line $productivityTriggers 1 '}'
    Add-Line $productivityTriggers 0 '}'
    $productivityTriggers.ToString()
}
