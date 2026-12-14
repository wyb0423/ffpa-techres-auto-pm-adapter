function Add-AutoPmSuccessState {
    param(
        [System.Text.StringBuilder]$Builder,
        [int]$Indent,
        [object]$Transition,
        [string]$WorkflowKey
    )

    $groupPrefix = "ffpa_ap_${WorkflowKey}_$($Transition.GroupKey)"
    $lastDirectionVar = "${groupPrefix}_last_$($Transition.Direction)"
    $oppositeDirection = if ($Transition.Direction -eq 'up') { 'down' } else { 'up' }
    $oppositeDirectionVar = "${groupPrefix}_last_${oppositeDirection}"
    $reversalVar = "${groupPrefix}_reversal"
    $oscillationLockVar = "${groupPrefix}_osc_lock"
    $groupCooldownVar = "${groupPrefix}_cooldown"

    Add-Line $Builder $Indent 'state = {'
    Add-Line $Builder ($Indent + 1) 'if = {'
    Add-Line $Builder ($Indent + 2) "limit = { has_variable = $oppositeDirectionVar }"
    Add-Line $Builder ($Indent + 2) 'if = {'
    Add-Line $Builder ($Indent + 3) "limit = { has_variable = $reversalVar }"
    Add-Line $Builder ($Indent + 3) "set_variable = { name = $oscillationLockVar value = 1 months = ffpa_auto_pm_oscillation_lock_months }"
    Add-Line $Builder ($Indent + 3) "remove_variable = $reversalVar"
    Add-Line $Builder ($Indent + 2) '}'
    Add-Line $Builder ($Indent + 2) 'else = {'
    Add-Line $Builder ($Indent + 3) "set_variable = { name = $reversalVar value = 1 months = ffpa_auto_pm_reversal_window_months }"
    Add-Line $Builder ($Indent + 2) '}'
    Add-Line $Builder ($Indent + 1) '}'
    Add-Line $Builder ($Indent + 1) "remove_variable = $oppositeDirectionVar"
    Add-Line $Builder ($Indent + 1) "set_variable = $lastDirectionVar"
    Add-Line $Builder ($Indent + 1) "set_variable = { name = $groupCooldownVar value = 1 months = ffpa_auto_pm_success_cooldown_months }"
    Add-Line $Builder $Indent '}'
    Add-Line $Builder $Indent 'if = {'
    Add-Line $Builder ($Indent + 1) "limit = { state = { has_variable = $oscillationLockVar } }"
    Add-Line $Builder ($Indent + 1) ('debug_log = "FFPA_PM|OSCILLATION_LOCK|{0}|{1}|{2}|configured duration"' -f $Transition.VarKey, $Transition.Building, $Transition.Pmg)
    Add-Line $Builder $Indent '}'
}

function Add-AutoPmCounterIncrement {
    param(
        [System.Text.StringBuilder]$Builder,
        [int]$Indent,
        [string]$CounterVar,
        [string]$OppositeVar
    )

    # change_variable does not create a missing variable reliably.  Keep the
    # increment self-initializing so partially repaired workflows
    # can still reach the two-check terminal state.
    Add-Line $Builder $Indent 'if = {'
    Add-Line $Builder ($Indent + 1) "limit = { state = { has_variable = $CounterVar } }"
    Add-Line $Builder ($Indent + 1) "state = { change_variable = { name = $CounterVar add = 1 } }"
    Add-Line $Builder $Indent '}'
    Add-Line $Builder $Indent 'else = {'
    Add-Line $Builder ($Indent + 1) "state = { set_variable = { name = $CounterVar value = 1 } }"
    Add-Line $Builder $Indent '}'
    Add-Line $Builder $Indent "state = { remove_variable = $OppositeVar }"
}

function New-AutoPmTrials {
    param($managedBuildings, $byBuilding, $buildingWorkflowKeys, $activeTransitions,
          $profileName, $registry, $productivityThresholds)

    # Pending-candidate and live-trial state machine.
    $trials = [System.Text.StringBuilder]::new()
    Add-Line $trials 0 '# Generated debounce, trial, productivity and rollback state machine.'

    Add-Line $trials 0 'ffpa_capture_auto_pm_productivity_band = {'
    for ($bandIndex = 0; $bandIndex -lt $productivityThresholds.Count; $bandIndex++) {
        $thresholdText = $productivityThresholds[$bandIndex].ToString('0.####', [Globalization.CultureInfo]::InvariantCulture)
        Add-Line $trials 1 "$(if ($bandIndex -eq 0) { 'if' } else { 'else_if' }) = {"
        Add-Line $trials 2 "limit = { earnings < $thresholdText }"
        Add-Line $trials 2 'state = {'
        Add-Line $trials 3 "set_variable = { name = `$BASELINE_VAR`$ value = $bandIndex }"
        Add-Line $trials 2 '}'
        Add-Line $trials 1 '}'
    }
    Add-Line $trials 1 'else = {'
    Add-Line $trials 2 'state = {'
    Add-Line $trials 3 "set_variable = { name = `$BASELINE_VAR`$ value = $($productivityThresholds.Count) }"
    Add-Line $trials 2 '}'
    Add-Line $trials 1 '}'
    Add-Line $trials 0 '}'
    Add-Line $trials 0

    # Reconcile once per state before entering the building loop.
    Add-AutoPmReconciliation $trials $registry $activeTransitions $profileName
    foreach ($building in $managedBuildings) {
        $workflowKey = $buildingWorkflowKeys[$building]
        Add-Line $trials 0 "ffpa_clear_auto_pm_workflow_${workflowKey} = {"
        Add-Line $trials 1 'state = {'
        Add-AutoPmWorkflowRemoval $trials 2 $workflowKey
        Add-Line $trials 1 '}'
        Add-Line $trials 0 '}'
        Add-Line $trials 0
    }

    Add-Line $trials 0 'ffpa_update_auto_pm_trials = {'
    Add-Line $trials 1 'every_scope_state = { ffpa_reconcile_auto_pm_state = yes }'
    Add-Line $trials 1 'every_scope_building = {'
    Add-Line $trials 2 'limit = {'
    Add-Line $trials 3 'level >= 1'
    Add-Line $trials 3 'OR = {'
    foreach ($building in $managedBuildings) {
        $workflowKey = $buildingWorkflowKeys[$building]
        Add-Line $trials 4 'AND = {'
        Add-Line $trials 5 "is_building_type = $building"
        Add-Line $trials 5 'state = {'
        Add-Line $trials 6 'OR = {'
        Add-Line $trials 7 "has_variable = ffpa_ap_${workflowKey}_pending"
        Add-Line $trials 7 "has_variable = ffpa_ap_${workflowKey}_trial"
        Add-Line $trials 6 '}'
        Add-Line $trials 5 '}'
        Add-Line $trials 4 '}'
    }
    Add-Line $trials 3 '}'
    Add-Line $trials 2 '}'
    foreach ($building in $managedBuildings) {
        $buildingTransitions = $byBuilding[$building]
        $workflowKey = $buildingWorkflowKeys[$building]
        $pendingVar = "ffpa_ap_${workflowKey}_pending"
        $pendingMonthsVar = "ffpa_ap_${workflowKey}_pending_months"
        $trialVar = "ffpa_ap_${workflowKey}_trial"
        $trialMonthsVar = "ffpa_ap_${workflowKey}_trial_months"
        $baselineVar = "ffpa_ap_${workflowKey}_baseline"
        $successVar = "ffpa_ap_${workflowKey}_success_checks"
        $failureVar = "ffpa_ap_${workflowKey}_failure_checks"
        $manualLockVar = "ffpa_ap_${workflowKey}_manual_lock"
        $clearEffect = "ffpa_clear_auto_pm_workflow_${workflowKey}"

        Add-Line $trials 2 'if = {'
        Add-Line $trials 3 "limit = { is_building_type = $building }"
        Add-Line $trials 3 'if = {'
        Add-Line $trials 4 "limit = { state = { has_variable = $pendingVar } }"
        foreach ($transition in $buildingTransitions) {
            $groupCooldownVar = "ffpa_ap_${workflowKey}_$($transition.GroupKey)_cooldown"
            $oscillationLockVar = "ffpa_ap_${workflowKey}_$($transition.GroupKey)_osc_lock"
            Add-Line $trials 4 'if = {'
            Add-Line $trials 5 "limit = { state = { has_variable = ffpa_pending_$($transition.VarKey) } }"
            Add-Line $trials 5 'if = {'
            Add-Line $trials 6 'limit = {'
            Add-AutoPmOwnerCheck $trials 7 $transition
            Add-Line $trials 7 "has_active_production_method = $($transition.Previous)"
            Add-Line $trials 7 'state = {'
            Add-Line $trials 8 'can_activate_production_method = {'
            Add-Line $trials 9 "building_type = $building"
            Add-Line $trials 9 "production_method = $($transition.Candidate)"
            Add-Line $trials 8 '}'
            Add-Line $trials 7 '}'
            Add-AutoPmPriceConditions $trials 7 $transition -InputThreshold 'ffpa_auto_pm_hold_input_price'
            Add-Line $trials 6 '}'
            Add-Line $trials 6 "state = { change_variable = { name = $pendingMonthsVar add = 1 } }"
            Add-Line $trials 6 'if = {'
            Add-Line $trials 7 "limit = { state = { var:$pendingMonthsVar >= ffpa_auto_pm_candidate_months } }"
            if ($transition.RollbackEnabled -and $transition.CheckProductivity) {
                Add-Line $trials 7 'ffpa_capture_auto_pm_productivity_band = {'
                Add-Line $trials 8 "BASELINE_VAR = $baselineVar"
                Add-Line $trials 7 '}'
            }
            Add-Line $trials 7 'state = {'
            Add-Line $trials 8 "set_variable = { name = $trialMonthsVar value = 0 }"
            if ($transition.RollbackEnabled -and $transition.CheckProductivity) {
                Add-Line $trials 8 "set_variable = { name = $successVar value = 0 }"
                Add-Line $trials 8 "set_variable = { name = $failureVar value = 0 }"
            }
            Add-Line $trials 8 "set_variable = $trialVar"
            Add-Line $trials 8 "set_variable = ffpa_trial_$($transition.VarKey)"
            Add-Line $trials 8 "remove_variable = $pendingVar"
            Add-Line $trials 8 "remove_variable = $pendingMonthsVar"
            Add-Line $trials 8 "remove_variable = ffpa_pending_$($transition.VarKey)"
            Add-Line $trials 7 '}'
            Add-Line $trials 7 ('debug_log = "FFPA_PM|TRIAL_START|{0}|{1}|{2}|{3}|{4}->{5}"' -f $transition.Direction.ToUpperInvariant(), $transition.VarKey, $building, $transition.Pmg, $transition.Previous, $transition.Candidate)
            Add-Line $trials 7 'state = {'
            Add-Line $trials 8 'activate_production_method = {'
            Add-Line $trials 9 "building_type = $building"
            Add-Line $trials 9 "production_method = $($transition.Candidate)"
            Add-Line $trials 8 '}'
            Add-Line $trials 7 '}'
            Add-Line $trials 6 '}'
            Add-Line $trials 5 '}'
            Add-Line $trials 5 'else = {'
            Add-Line $trials 6 "state = { remove_variable = ffpa_pending_$($transition.VarKey) }"
            Add-Line $trials 6 ('debug_log = "FFPA_PM|CANDIDATE_CANCEL|{0}|{1}|{2}|conditions no longer hold"' -f $transition.VarKey, $building, $transition.Pmg)
            Add-Line $trials 6 "$clearEffect = yes"
            Add-Line $trials 5 '}'
            Add-Line $trials 4 '}'
        }
        Add-Line $trials 3 '}'

        Add-Line $trials 3 'if = {'
        Add-Line $trials 4 "limit = { state = { has_variable = $trialVar } }"
        Add-Line $trials 4 "state = { change_variable = { name = $trialMonthsVar add = 1 } }"
        foreach ($transition in $buildingTransitions) {
            $groupCooldownVar = "ffpa_ap_${workflowKey}_$($transition.GroupKey)_cooldown"
            Add-Line $trials 4 'if = {'
            Add-Line $trials 5 "limit = { state = { has_variable = ffpa_trial_$($transition.VarKey) } }"
            Add-Line $trials 5 'if = {'
            Add-Line $trials 6 "limit = { NOT = { has_active_production_method = $($transition.Candidate) } }"
            Add-Line $trials 6 "state = { remove_variable = ffpa_trial_$($transition.VarKey) }"
            Add-Line $trials 6 ('debug_log = "FFPA_PM|EXTERNAL_CANCEL|{0}|{1}|{2}|candidate PM no longer active; 12 month manual lock"' -f $transition.VarKey, $building, $transition.Pmg)
            Add-Line $trials 6 "$clearEffect = yes"
            Add-Line $trials 6 "state = { set_variable = { name = $manualLockVar value = 1 months = ffpa_auto_pm_manual_lock_months } }"
            Add-Line $trials 5 '}'
            if ($transition.RollbackEnabled -and $transition.Inputs.Count -gt 0) {
                Add-Line $trials 5 'else_if = {'
                Add-Line $trials 6 'limit = {'
                Add-AutoPmEmergencyChecks $trials $transition
                Add-Line $trials 6 '}'
                Add-Line $trials 6 "state = { activate_production_method = { building_type = $building production_method = $($transition.Previous) } }"
                Add-Line $trials 6 "state = { remove_variable = ffpa_trial_$($transition.VarKey) }"
                Add-Line $trials 6 ('debug_log = "FFPA_PM|EMERGENCY_ROLLBACK|{0}|{1}|{2}|{3}->{4}"' -f $transition.VarKey, $building, $transition.Pmg, $transition.Candidate, $transition.Previous)
                Add-Line $trials 6 "$clearEffect = yes"
                Add-Line $trials 6 "state = { set_variable = { name = $groupCooldownVar value = 1 months = ffpa_auto_pm_failure_cooldown_months } }"
                Add-Line $trials 5 '}'
            }
            if ($transition.RollbackEnabled -and $transition.CheckProductivity) {
                # Old saves may contain live trials created before the counters were
                # initialized.  Preserve the active PM and captured baseline, then
                # give the repaired trial a fresh observation window.
                Add-Line $trials 5 'else_if = {'
                Add-Line $trials 6 'limit = {'
                Add-Line $trials 7 'state = {'
                Add-Line $trials 8 "NOT = { has_variable = $successVar }"
                Add-Line $trials 8 "NOT = { has_variable = $failureVar }"
                Add-Line $trials 7 '}'
                Add-Line $trials 6 '}'
                Add-Line $trials 6 'state = {'
                Add-Line $trials 7 "set_variable = { name = $successVar value = 0 }"
                Add-Line $trials 7 "set_variable = { name = $failureVar value = 0 }"
                Add-Line $trials 7 "set_variable = { name = $trialMonthsVar value = 0 }"
                Add-Line $trials 6 '}'
                Add-Line $trials 6 ('debug_log = "FFPA_PM|COUNTER_REPAIR|{0}|{1}|{2}|{3}|observation restarted"' -f $transition.VarKey, $building, $transition.Pmg, $transition.Direction.ToUpperInvariant())
                Add-Line $trials 5 '}'
            }
            Add-Line $trials 5 'else_if = {'
            Add-Line $trials 6 "limit = { state = { var:$trialMonthsVar >= $($transition.Observation) } }"
            if ($transition.RollbackEnabled -and $transition.CheckProductivity) {
                Add-Line $trials 6 'if = {'
                Add-Line $trials 7 'limit = {'
                Add-Line $trials 8 'AND = {'
                Add-Line $trials 9 'ffpa_auto_pm_productivity_improved = {'
                Add-Line $trials 10 "BASELINE_VAR = $baselineVar"
                Add-Line $trials 9 '}'
                Add-Line $trials 9 'OR = { weekly_profit > 0 is_subsidized = yes }'
                Add-Line $trials 8 '}'
                Add-Line $trials 7 '}'
                Add-AutoPmCounterIncrement -Builder $trials -Indent 7 -CounterVar $successVar -OppositeVar $failureVar
                Add-Line $trials 7 ('debug_log = "FFPA_PM|EVAL_PASS|{0}|{1}|{2}|{3}"' -f $transition.VarKey, $building, $transition.Pmg, $transition.Direction.ToUpperInvariant())
                Add-Line $trials 7 'if = {'
                Add-Line $trials 8 "limit = { state = { var:$successVar >= 2 } }"
                Add-Line $trials 8 "state = { remove_variable = ffpa_trial_$($transition.VarKey) }"
                Add-Line $trials 8 ('debug_log = "FFPA_PM|KEEP|{0}|{1}|{2}|{3}|{4}"' -f $transition.VarKey, $building, $transition.Pmg, $transition.Direction.ToUpperInvariant(), $transition.Candidate)
                Add-Line $trials 8 "$clearEffect = yes"
                Add-AutoPmSuccessState -Builder $trials -Indent 8 -Transition $transition -WorkflowKey $workflowKey
                Add-Line $trials 7 '}'
                Add-Line $trials 6 '}'
                Add-Line $trials 6 'else = {'
                Add-AutoPmCounterIncrement -Builder $trials -Indent 7 -CounterVar $failureVar -OppositeVar $successVar
                Add-Line $trials 7 'if = {'
                Add-Line $trials 8 'limit = {'
                Add-Line $trials 9 'NOT = {'
                Add-Line $trials 10 'ffpa_auto_pm_productivity_improved = {'
                Add-Line $trials 11 "BASELINE_VAR = $baselineVar"
                Add-Line $trials 10 '}'
                Add-Line $trials 9 '}'
                Add-Line $trials 8 '}'
                # The hydroelectric earnings message resolved to unrelated localization in 1.15.3.
                $tracePrefix = if ($transition.VarKey -eq 't0456') { 'trace ' } else { '' }
                Add-Line $trials 8 ('debug_log = "{4}FFPA_PM|EVAL_FAIL|{0}|{1}|{2}|{3}|EARNINGS"' -f $transition.VarKey, $building, $transition.Pmg, $transition.Direction.ToUpperInvariant(), $tracePrefix)
                Add-Line $trials 7 '}'
                Add-Line $trials 7 'else = {'
                Add-Line $trials 8 ('debug_log = "FFPA_PM|EVAL_FAIL|{0}|{1}|{2}|{3}|WEEKLY_PROFIT"' -f $transition.VarKey, $building, $transition.Pmg, $transition.Direction.ToUpperInvariant())
                Add-Line $trials 7 '}'
                Add-Line $trials 7 'if = {'
                Add-Line $trials 8 "limit = { state = { var:$failureVar >= 2 } }"
                Add-Line $trials 8 "state = { activate_production_method = { building_type = $building production_method = $($transition.Previous) } }"
                Add-Line $trials 8 "state = { remove_variable = ffpa_trial_$($transition.VarKey) }"
                Add-Line $trials 8 ('debug_log = "FFPA_PM|ROLLBACK|{0}|{1}|{2}|{3}->{4}"' -f $transition.VarKey, $building, $transition.Pmg, $transition.Candidate, $transition.Previous)
                Add-Line $trials 8 "$clearEffect = yes"
                Add-Line $trials 8 "state = { set_variable = { name = $groupCooldownVar value = 1 months = ffpa_auto_pm_failure_cooldown_months } }"
                Add-Line $trials 7 '}'
                Add-Line $trials 6 '}'
            }
            else {
                Add-Line $trials 6 "state = { remove_variable = ffpa_trial_$($transition.VarKey) }"
                if ($transition.Automation) {
                    Add-Line $trials 6 ('debug_log = "FFPA_PM|KEEP_NO_ROLLBACK|{0}|{1}|{2}|{3}|automation or transportation trial retained unconditionally"' -f $transition.VarKey, $building, $transition.Pmg, $transition.Direction.ToUpperInvariant())
                }
                else {
                    Add-Line $trials 6 ('debug_log = "FFPA_PM|SUCCESS_NO_PRODUCTIVITY|{0}|{1}|{2}"' -f $transition.VarKey, $building, $transition.Candidate)
                }
                Add-Line $trials 6 "$clearEffect = yes"
                Add-AutoPmSuccessState -Builder $trials -Indent 6 -Transition $transition -WorkflowKey $workflowKey
            }
            Add-Line $trials 5 '}'
            Add-Line $trials 4 '}'
        }
        Add-Line $trials 3 '}'
        Add-Line $trials 2 '}'
    }
    Add-Line $trials 1 '}'
    Add-Line $trials 0 '}'
    $trials.ToString()
}
