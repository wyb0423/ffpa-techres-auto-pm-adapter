param(
    [Parameter(Mandatory = $true)]
    [string]$GameRoot,
    [Parameter(Mandatory = $true)]
    [string]$WorkshopRoot,
    [string]$TechResId = '3472248460',
    [string]$AutoPmId = '3353797125',
    [string]$AutoAutomationId = '3344726320',
    [string]$LoadOrderFile,
    [switch]$Standalone,
    [Parameter(Mandatory = $true)]
    [string]$OutputRoot
)

$ErrorActionPreference = 'Stop'

. "$PSScriptRoot/auto_pm_ids.ps1"
. "$PSScriptRoot/auto_pm_sources.ps1"
. "$PSScriptRoot/auto_pm_recovery.ps1"
. "$PSScriptRoot/auto_pm_prices.ps1"
. "$PSScriptRoot/auto_pm_selectors.ps1"
. "$PSScriptRoot/auto_pm_trials.ps1"

function Add-Line {
    param([System.Text.StringBuilder]$Builder, [int]$Indent, [string]$Text = '')
    [void]$Builder.Append(("`t" * $Indent) + $Text + "`r`n")
}

$techRoot = Join-Path $WorkshopRoot $TechResId
$autoPmRoot = Join-Path $WorkshopRoot $AutoPmId
$autoAutomationRoot = Join-Path $WorkshopRoot $AutoAutomationId
$sourceMap = Get-AutoPmInputs $GameRoot $techRoot $autoPmRoot $autoAutomationRoot -LoadOrderFile $LoadOrderFile -Standalone:$Standalone
$profileName = if ($Standalone -or !@($sourceMap.Sources.Values | Where-Object { $_ -ne $TechResId }).Count) {
    'standalone'
} else { 'playset' }
$registry = Import-AutoPmRegistry
$baseBuildings = Read-Database $sourceMap -Directory (Join-Path $GameRoot 'common\buildings') -Kind 'building'
$basePmgs = Read-Database $sourceMap -Directory (Join-Path $GameRoot 'common\production_method_groups') -Kind 'pmg'
$basePms = Read-Database $sourceMap -Directory (Join-Path $GameRoot 'common\production_methods') -Kind 'pm'

$buildings = Apply-Operations $sourceMap -Base $baseBuildings -Directory (Join-Path $techRoot 'common\buildings') -Kind 'building' -ListField 'production_method_groups' -ListPrefix 'pmg_'
$pmgs = Apply-Operations $sourceMap -Base $basePmgs -Directory (Join-Path $techRoot 'common\production_method_groups') -Kind 'pmg' -ListField 'production_methods' -ListPrefix 'pm_'

$pmBodies = [ordered]@{}
foreach ($key in $basePms.Keys) { $pmBodies[$key] = $basePms[$key].Body }
$newPmIds = [System.Collections.Generic.HashSet[string]]::new()
$sourceMap.Files[(Join-Path $techRoot 'common\production_methods')] | ForEach-Object {
    Get-TopBlocks -Path $_.FullName -Kind 'pm' | ForEach-Object {
        if (-not $basePms.Contains($_.Key)) { [void]$newPmIds.Add($_.Key) }
        $pmBodies[$_.Key] = $_.Body
    }
}

$newBuildingCategories = [ordered]@{
    building_advancedores_mine = 'ffpa_auto_pm_resources'
    building_bauxite_mine = 'ffpa_auto_pm_resources'
    building_commonores_mine = 'ffpa_auto_pm_resources'
    building_copper_mine = 'ffpa_auto_pm_resources'
    building_rare_earths_mine = 'ffpa_auto_pm_resources'
    building_uranium_mine = 'ffpa_auto_pm_resources'
    building_natural_gas_rig = 'ffpa_auto_pm_resources'
    building_hydroponic = 'ffpa_auto_pm_agriculture_water'
    building_water_plant = 'ffpa_auto_pm_agriculture_water'
    building_alloys_plant = 'ffpa_auto_pm_chemicals_materials'
    building_battery_plant = 'ffpa_auto_pm_chemicals_materials'
    building_pharmaceuticals_industry = 'ffpa_auto_pm_chemicals_materials'
    building_mendelejew_hydrogenation_plants = 'ffpa_auto_pm_chemicals_materials'
    building_mendelejew_synthetic_rubber_factory = 'ffpa_auto_pm_chemicals_materials'
    building_robotics_industry = 'ffpa_auto_pm_machinery_aerospace'
    building_aircraft_industry = 'ffpa_auto_pm_machinery_aerospace'
    building_processors_foundry = 'ffpa_auto_pm_electronics_hardware'
    building_electronics_industry = 'ffpa_auto_pm_electronics_hardware'
    building_computer_assembly_plant = 'ffpa_auto_pm_electronics_hardware'
    building_consumer_electronics_industry = 'ffpa_auto_pm_electronics_hardware'
    building_software_industry = 'ffpa_auto_pm_digital'
    building_datacenter_industry = 'ffpa_auto_pm_digital'
    building_telecommunications_industry = 'ffpa_auto_pm_digital'
    building_interactive_media_industry = 'ffpa_auto_pm_digital'
    building_office = 'ffpa_auto_pm_business_logistics'
    building_ecommerce_logistics = 'ffpa_auto_pm_business_logistics'
    building_hydroelectric_power_plant = 'ffpa_auto_pm_energy'
    building_geothermal_power_plant = 'ffpa_auto_pm_energy'
    building_renewable_energy_power_plant = 'ffpa_auto_pm_energy'
    building_fusion_power_plant = 'ffpa_auto_pm_energy'
    building_airport = 'ffpa_auto_pm_transport_urban'
    building_elgar_opera = 'ffpa_auto_pm_culture'
    building_instrument_workshops = 'ffpa_auto_pm_culture'
    building_manzoni_publishing_industry = 'ffpa_auto_pm_culture'
    building_research_center = 'ffpa_auto_pm_research'
}

$nonEconomicBuildings = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    'building_airport', 'building_research_center', 'building_government_administration',
    'building_university', 'building_port', 'building_construction_sector',
    'building_power_grid_station', 'building_nuclear_weapons_silo', 'building_modern_state_baseline'
))

# These upstream Auto-Apply PM building types need full bidirectional handling
# even when Tech & Res only adds automation groups rather than an ordinary PM.
$forcedBidirectionalProductionBuildings = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    'building_explosives_factory'
))

$farmBuildings = @('building_rye_farm','building_wheat_farm','building_rice_farm','building_maize_farm','building_millet_farm')
$mineBuildings = @('building_coal_mine','building_iron_mine','building_lead_mine','building_sulfur_mine','building_gold_mine')
$plantationBuildings = @('building_coffee_plantation','building_cotton_plantation','building_dye_plantation','building_opium_plantation','building_tea_plantation','building_tobacco_plantation','building_sugar_plantation','building_banana_plantation','building_silk_plantation','building_vineyard','building_rubber_plantation')

$autoPmEffects = [ordered]@{}
$autoPmEffectBodies = [ordered]@{}
$sourceMap.Files[(Join-Path $autoPmRoot 'common\scripted_effects')] | ForEach-Object {
    Get-TopBlocks -Path $_.FullName -Kind 'zw_effect' | ForEach-Object {
        $autoPmEffectBodies[$_.Key] = $_.Body
        $buildingMatch = [regex]::Match($_.Body, '\bis_building_type\s*=\s*(building_[A-Za-z0-9_]+)')
        if ($buildingMatch.Success) {
            $autoPmEffects[$buildingMatch.Groups[1].Value] = $_.Key
        }
    }
}

$autoAutomationEffectBodies = [ordered]@{}
$sourceMap.Files[(Join-Path $autoAutomationRoot 'common\scripted_effects')] | ForEach-Object {
    Get-TopBlocks -Path $_.FullName -Kind 'zw_effect' | ForEach-Object {
        $autoAutomationEffectBodies[$_.Key] = $_.Body
    }
}

# The automation mod does not consistently use "automation" in PMG names.
# Treat its authored target PMs as the source of truth so tractors, refrigerated
# storage, logging/oil transport, fences, tools, and similar chains stay under
# the automation/transportation log rather than the ordinary-production log.
$upstreamAutomationPmIds = [System.Collections.Generic.HashSet[string]]::new()
$upstreamTransportationPmIds = [System.Collections.Generic.HashSet[string]]::new()
$upstreamAutomationBuildingPmPairs = [System.Collections.Generic.HashSet[string]]::new()
foreach ($match in [regex]::Matches($autoAutomationEffectBodies['zw_effect_auto_pm_automation'], '\bproduction_method\s*=\s*(pm_[A-Za-z0-9_-]+)')) {
    [void]$upstreamAutomationPmIds.Add($match.Groups[1].Value)
}
foreach ($match in [regex]::Matches($autoAutomationEffectBodies['zw_effect_auto_pm_transportation'], '\bproduction_method\s*=\s*(pm_[A-Za-z0-9_-]+)')) {
    [void]$upstreamTransportationPmIds.Add($match.Groups[1].Value)
}
foreach ($effectName in @('zw_effect_auto_pm_automation','zw_effect_auto_pm_transportation')) {
    foreach ($block in [regex]::Matches($autoAutomationEffectBodies[$effectName], '(?s)\bactivate_production_method\s*=\s*\{(.*?)\}')) {
        $buildingMatch = [regex]::Match($block.Groups[1].Value, '\bbuilding_type\s*=\s*(building_[A-Za-z0-9_-]+)')
        $methodMatch = [regex]::Match($block.Groups[1].Value, '\bproduction_method\s*=\s*(pm_[A-Za-z0-9_-]+)')
        if ($buildingMatch.Success -and $methodMatch.Success) {
            [void]$upstreamAutomationBuildingPmPairs.Add("$($buildingMatch.Groups[1].Value)|$($methodMatch.Groups[1].Value)")
        }
    }
}

function Get-ExistingGate([string]$Building) {
    if ($farmBuildings -contains $Building) { return 'zw_var_auto_pm_building_group_farms' }
    if ($mineBuildings -contains $Building) { return 'zw_var_auto_pm_building_group_mines' }
    if ($plantationBuildings -contains $Building) { return 'zw_var_auto_pm_building_group_plantations' }
    $effect = $autoPmEffects[$Building]
    if ($effect) {
        $candidate = $effect -replace '^zw_effect_auto_pm_', 'zw_var_auto_pm_'
        return $candidate
    }
    $null
}

function Test-IsAutomationGroup([string]$Pmg) {
    $Pmg -match 'automation|data_optimization|data_transportation|^pmg_transportation_building_natural_gas_rig$|^pmg_transport_building_ecommerce_logistics$|^pmg_transport_infrastructure_building_railway$'
}

function Test-IsAutomationPmg {
    param([string]$Pmg, [string[]]$Methods)

    if (Test-IsAutomationGroup $Pmg) { return $true }
    foreach ($method in $Methods) {
        if ($upstreamAutomationPmIds.Contains($method) -or $upstreamTransportationPmIds.Contains($method)) {
            return $true
        }
    }
    $false
}

function Test-IsTransportPmg {
    param([string]$Pmg, [string[]]$Methods)

    if ($Pmg -match 'train_automation|transportation|transport_automation|transport_infrastructure|transport_building|data_transportation') {
        return $true
    }
    foreach ($method in $Methods) {
        if ($upstreamTransportationPmIds.Contains($method)) { return $true }
    }
    $false
}

function Test-IsSpecializationGroup([string]$Pmg) {
    $Pmg -match 'ownership|military|training|conscription|secondary|specialization|production_focus|product_focus|byproduct'
}

function Get-AutomationGate {
    param(
        [string]$Pmg,
        [string]$Candidate,
        [string[]]$Inputs,
        [bool]$Down,
        [bool]$Transport
    )

    if ($Transport) { return 'zw_var_auto_pm_transportation' }
    if ($Down) { return 'zw_var_auto_pm_automation_basic' }

    $needsOil = @($Inputs | Where-Object { $_ -in @('oil','lubricant','heavy_fuel','light_fuel','gas') }).Count -gt 0
    $needsElectric = $Pmg -match 'data_optimization' -or
        $Inputs -contains 'electricity' -or $Inputs -contains 'global_electricity' -or
        $Candidate -match 'electric|robot|iot|internet|digital|advanced_assembly|ai_|algorithm|cnc|photolithography|smart_grid|drone|computer|surface_mount|automated_hydro|closed_loop'
    if ($needsOil -and $needsElectric) { return 'zw_var_auto_pm_automation_electric+zw_var_auto_pm_automation_oil' }
    if ($needsOil) { return 'zw_var_auto_pm_automation_oil' }
    if ($needsElectric) { return 'zw_var_auto_pm_automation_electric' }
    'zw_var_auto_pm_automation_basic'
}

$transitions = [System.Collections.Generic.List[object]]::new()
$additionalTransitions = [System.Collections.Generic.List[object]]::new()
$transitionKeys = [System.Collections.Generic.HashSet[string]]::new()
$productionBuildings = [System.Collections.Generic.HashSet[string]]::new()
$automationBuildings = [System.Collections.Generic.HashSet[string]]::new()
$activeAutomationPmgs = [System.Collections.Generic.HashSet[string]]::new()

function New-AutoPmTransition {
    param(
        [string]$Building,
        [string]$Pmg,
        [string]$Previous,
        [string]$Candidate,
        [ValidateSet('up','down')][string]$Direction,
        [string]$Gate,
        [bool]$Automation,
        [bool]$Transport,
        [bool]$CheckProductivity
    )

    $sourceInputAmounts = Get-GoodsAmounts -Body $pmBodies[$Previous] -Direction 'input'
    $targetInputAmounts = Get-GoodsAmounts -Body $pmBodies[$Candidate] -Direction 'input'
    $sourceOutputAmounts = Get-GoodsAmounts -Body $pmBodies[$Previous] -Direction 'output'
    $targetOutputAmounts = Get-GoodsAmounts -Body $pmBodies[$Candidate] -Direction 'output'
    $increasedInputs = @(Get-IncreasedGoods -Source $sourceInputAmounts -Target $targetInputAmounts)
    $reducedInputs = @(Get-IncreasedGoods -Source $targetInputAmounts -Target $sourceInputAmounts)
    $increasedOutputs = @(Get-IncreasedGoods -Source $sourceOutputAmounts -Target $targetOutputAmounts)
    $reducedOutputs = @(Get-IncreasedGoods -Source $targetOutputAmounts -Target $sourceOutputAmounts)

    # Fall back to presence-only parsing for scripted/non-literal amounts.
    if ($increasedInputs.Count -eq 0 -and $Direction -eq 'up') {
        $increasedInputs = @(Get-Goods -Body $pmBodies[$Candidate] -Direction 'input')
    }
    if ($increasedOutputs.Count -eq 0 -and $Direction -eq 'up') {
        $increasedOutputs = @(Get-Goods -Body $pmBodies[$Candidate] -Direction 'output')
    }

    [pscustomobject]@{
        Building = $Building
        Pmg = $Pmg
        Previous = $Previous
        Candidate = $Candidate
        Direction = $Direction
        Inputs = $increasedInputs
        Outputs = $increasedOutputs
        PressureInputs = $reducedInputs
        ReducedOutputs = $reducedOutputs
        Gate = $Gate
        ExclusionGate = if (-not $Automation -and $newBuildingCategories.Contains($Building)) { "ffpa_auto_pm_exclude_${Building}" } else { $null }
        Automation = $Automation
        Transport = if ($Automation) { $Transport } else { $false }
        Observation = if ($Automation) { 'ffpa_auto_pm_automation_observation_months' } else { 'ffpa_auto_pm_production_observation_months' }
        CheckProductivity = $CheckProductivity
        RollbackEnabled = -not $Automation
        CandidateEnabled = -not ($Automation -and $Direction -eq 'down')
    }
}

foreach ($building in $buildings.Keys) {
    $isNewManaged = $newBuildingCategories.Contains($building)
    $isExistingManaged = $autoPmEffects.Contains($building) -or $farmBuildings -contains $building -or $mineBuildings -contains $building -or $plantationBuildings -contains $building
    $buildingPmgs = @($buildings[$building].Items | Where-Object { $pmgs.Contains($_) })
    $hasManagedAutomation = $false
    $hasManagedProduction = $false
    foreach ($buildingPmg in $buildingPmgs) {
        $buildingMethods = @($pmgs[$buildingPmg].Items)
        foreach ($method in $buildingMethods) {
            if (-not $newPmIds.Contains($method)) { continue }
            if (Test-IsAutomationPmg -Pmg $buildingPmg -Methods $buildingMethods) { $hasManagedAutomation = $true }
            else { $hasManagedProduction = $true }
            break
        }
    }

    foreach ($pmg in $buildingPmgs) {
        $methods = @($pmgs[$pmg].Items)
        if ($methods.Count -lt 2) { continue }
        $isAutomation = Test-IsAutomationPmg -Pmg $pmg -Methods $methods
        $isTransport = $isAutomation -and (Test-IsTransportPmg -Pmg $pmg -Methods $methods)
        if ($isAutomation) {
            if (-not $hasManagedAutomation) { continue }
            [void]$automationBuildings.Add($building)
            [void]$activeAutomationPmgs.Add($pmg)
        }
        elseif (-not ($isNewManaged -or ($isExistingManaged -and ($hasManagedProduction -or $forcedBidirectionalProductionBuildings.Contains($building))))) { continue }
        elseif ($pmg -match 'ownership|training|conscription') { continue }

        $productionGate = if ($isNewManaged) { $newBuildingCategories[$building] } else { Get-ExistingGate $building }
        if (-not $isAutomation -and -not $productionGate) { continue }
        if (-not $isAutomation) { [void]$productionBuildings.Add($building) }
        $checkProductivity = -not $nonEconomicBuildings.Contains($building)
        $allowDown = $checkProductivity -and -not (Test-IsSpecializationGroup $pmg)

        for ($index = 1; $index -lt $methods.Count; $index++) {
            $lower = $methods[$index - 1]
            $upper = $methods[$index]
            if (-not $pmBodies.Contains($lower) -or -not $pmBodies.Contains($upper)) { continue }

            $upperInputs = @(Get-Goods -Body $pmBodies[$upper] -Direction 'input')
            $upGate = if ($isAutomation) { Get-AutomationGate -Pmg $pmg -Candidate $upper -Inputs $upperInputs -Down $false -Transport $isTransport } else { $productionGate }
            $upTransition = New-AutoPmTransition -Building $building -Pmg $pmg -Previous $lower -Candidate $upper -Direction up -Gate $upGate -Automation $isAutomation -Transport $isTransport -CheckProductivity $checkProductivity
            $edgeKey = "${building}|${pmg}|${lower}|${upper}"

            # Order controls selector priority only. IDs come from the registry.
            $priorityUpgrade = if ($pmg -match 'ownership|military|training|conscription') {
                $false
            }
            elseif ($isAutomation) {
                $newPmIds.Contains($upper)
            }
            else {
                $isNewManaged -or $newPmIds.Contains($upper)
            }
            if ($priorityUpgrade) {
                $transitions.Add($upTransition)
                [void]$transitionKeys.Add($edgeKey)
            }
            elseif ($transitionKeys.Add($edgeKey)) {
                $additionalTransitions.Add($upTransition)
            }

            if ($allowDown) {
                $lowerInputs = @(Get-Goods -Body $pmBodies[$lower] -Direction 'input')
                $downGate = if ($isAutomation) { Get-AutomationGate -Pmg $pmg -Candidate $lower -Inputs $lowerInputs -Down $true -Transport $isTransport } else { $productionGate }
                $downTransition = New-AutoPmTransition -Building $building -Pmg $pmg -Previous $upper -Candidate $lower -Direction down -Gate $downGate -Automation $isAutomation -Transport $isTransport -CheckProductivity $checkProductivity
                $additionalTransitions.Add($downTransition)
            }
        }
    }
}

foreach ($transition in $additionalTransitions) { $transitions.Add($transition) }

$edgeIdentities = [System.Collections.Generic.HashSet[string]]::new()
foreach ($transition in $transitions) {
    $identity = "$($transition.Building)|$($transition.Pmg)|$($transition.Previous)|$($transition.Candidate)"
    if (-not $edgeIdentities.Add($identity)) { throw "Duplicate generated transition: $identity" }
}
foreach ($transition in @($transitions | Where-Object Direction -eq 'down')) {
    $reverseIdentity = "$($transition.Building)|$($transition.Pmg)|$($transition.Candidate)|$($transition.Previous)"
    if (-not $edgeIdentities.Contains($reverseIdentity)) { throw "Downward transition has no upward reverse: $reverseIdentity" }
}

$coveredAutomationBuildingPmPairs = [System.Collections.Generic.HashSet[string]]::new()
foreach ($transition in @($transitions | Where-Object { $_.Automation -and $_.CandidateEnabled })) {
    [void]$coveredAutomationBuildingPmPairs.Add("$($transition.Building)|$($transition.Previous)")
    [void]$coveredAutomationBuildingPmPairs.Add("$($transition.Building)|$($transition.Candidate)")
}
$missingUpstreamAutomationPairs = @($upstreamAutomationBuildingPmPairs | Where-Object { -not $coveredAutomationBuildingPmPairs.Contains($_) } | Sort-Object)
if ($missingUpstreamAutomationPairs.Count) {
    throw "Upstream automation building/PM pairs misclassified or uncovered: $($missingUpstreamAutomationPairs -join ', ')"
}
$explosivesProductionTransitions = @($transitions | Where-Object { $_.Building -eq 'building_explosives_factory' -and -not $_.Automation })
if (-not ($explosivesProductionTransitions | Where-Object Direction -eq 'up') -or -not ($explosivesProductionTransitions | Where-Object Direction -eq 'down')) {
    throw 'Explosives factory ordinary production chain is not covered in both directions'
}
$controlledNewProductionBuildings = @($transitions |
    Where-Object { -not $_.Automation -and $_.ExclusionGate } |
    Select-Object -ExpandProperty Building -Unique)
$eligibleNewProductionBuildings = @($newBuildingCategories.Keys |
    Where-Object { $productionBuildings.Contains($_) })
$missingNewBuildingControls = @($eligibleNewProductionBuildings |
    Where-Object { $_ -notin $controlledNewProductionBuildings })
if ($missingNewBuildingControls.Count) {
    throw "New Tech & Res buildings lack per-building production controls: $($missingNewBuildingControls -join ', ')"
}

Set-AutoPmIdentities $registry $transitions
Assert-AutoPmPrices $transitions $profileName
$buildingWorkflowKeys = $registry.Buildings
$activeTransitions = @($transitions | Where-Object CandidateEnabled)
$retiredAutomationDownTransitions = @($transitions | Where-Object { $_.Automation -and -not $_.CandidateEnabled })
if (@($activeTransitions | Where-Object { $_.Automation -and $_.Direction -eq 'down' }).Count) {
    throw 'Automation or transportation downward candidates remain enabled'
}

# `earnings` is exposed as a building trigger, not as a storable numeric link.
# Capture it into a geometric band using only documented trigger comparisons.
# Acceptance uses the lower boundary of that same band.  This tolerates normal
# within-band noise (at most about a 1.96% decline for ordinary 2% bands) without
# relying on the invalid `value = earnings`.
$productivityThresholds = [System.Collections.Generic.List[decimal]]::new()
$productivityThreshold = [decimal]0.5
$productivityBandMultiplier = [decimal]1.02
while ($productivityThreshold -le [decimal]1000000) {
    $roundedThreshold = [decimal]::Round($productivityThreshold, 4)
    if ($productivityThresholds.Count -eq 0 -or $roundedThreshold -gt $productivityThresholds[$productivityThresholds.Count - 1]) {
        $productivityThresholds.Add($roundedThreshold)
    }
    $productivityThreshold *= $productivityBandMultiplier
}
$capturedProductivityBandCount = $productivityThresholds.Count + 1

$buildInputs = @{
    managedBuildings = $transitions.Building | Sort-Object -Unique
    byBuilding = $activeTransitions | Group-Object -Property Building -AsHashTable
    buildingWorkflowKeys = $buildingWorkflowKeys
    activeTransitions = $activeTransitions
}
$managerInputs = @{
    autoPmEffects = $autoPmEffects
    newBuildingCategories = $newBuildingCategories
    productionBuildings = $productionBuildings
}

$selectorText = New-AutoPmSelectors @buildInputs @managerInputs -autoPmEffectBodies $autoPmEffectBodies -autoAutomationEffectBodies $autoAutomationEffectBodies
$trialText = New-AutoPmTrials @buildInputs -registry $registry -profileName $profileName -productivityThresholds $productivityThresholds
$triggerText = New-AutoPmTriggers @buildInputs @managerInputs -productivityThresholds $productivityThresholds

$effectsPath = Join-Path $OutputRoot 'common\scripted_effects\ffpa_generated_auto_pm_effects.txt'
$trialsPath = Join-Path $OutputRoot 'common\scripted_effects\ffpa_generated_auto_pm_trials.txt'
$triggersPath = Join-Path $OutputRoot 'common\scripted_triggers\ffpa_generated_auto_pm_triggers.txt'

$economicRollbackTransitionCount = @($activeTransitions | Where-Object { $_.RollbackEnabled -and $_.CheckProductivity }).Count
$emergencyRollbackTransitionCount = @($activeTransitions | Where-Object {
    $_.RollbackEnabled -and $_.Inputs.Count -gt 0
}).Count
$automationNoRollbackTransitionCount = @($activeTransitions | Where-Object Automation).Count
$counterRepairCount = [regex]::Matches($trialText, 'FFPA_PM\|COUNTER_REPAIR\|').Count
$successCounterZeroCount = [regex]::Matches($trialText, 'set_variable = \{ name = ffpa_ap_[A-Za-z0-9_]+_success_checks value = 0 \}').Count
$failureCounterZeroCount = [regex]::Matches($trialText, 'set_variable = \{ name = ffpa_ap_[A-Za-z0-9_]+_failure_checks value = 0 \}').Count
$successCounterOneCount = [regex]::Matches($trialText, 'set_variable = \{ name = ffpa_ap_[A-Za-z0-9_]+_success_checks value = 1 \}').Count
$failureCounterOneCount = [regex]::Matches($trialText, 'set_variable = \{ name = ffpa_ap_[A-Za-z0-9_]+_failure_checks value = 1 \}').Count
$regularRollbackCount = [regex]::Matches($trialText, 'FFPA_PM\|ROLLBACK\|').Count
$emergencyRollbackCount = [regex]::Matches($trialText, 'FFPA_PM\|EMERGENCY_ROLLBACK\|').Count
$noRollbackKeepCount = [regex]::Matches($trialText, 'FFPA_PM\|KEEP_NO_ROLLBACK\|').Count
$capturedBandAssignmentCount = [regex]::Matches($trialText, 'set_variable = \{ name = \$BASELINE_VAR\$ value = [0-9]+ \}').Count
$acceptanceBandBranchCount = [regex]::Matches($triggerText, 'state = \{ var:\$BASELINE_VAR\$ = [0-9]+ \}').Count
if ($counterRepairCount -ne $economicRollbackTransitionCount) { throw "Expected $economicRollbackTransitionCount counter-repair branches, got $counterRepairCount" }
if ($successCounterZeroCount -ne ($economicRollbackTransitionCount * 2)) { throw "Expected $($economicRollbackTransitionCount * 2) success-counter zero initializers, got $successCounterZeroCount" }
if ($failureCounterZeroCount -ne ($economicRollbackTransitionCount * 2)) { throw "Expected $($economicRollbackTransitionCount * 2) failure-counter zero initializers, got $failureCounterZeroCount" }
if ($successCounterOneCount -ne $economicRollbackTransitionCount) { throw "Expected $economicRollbackTransitionCount self-initializing success increments, got $successCounterOneCount" }
if ($failureCounterOneCount -ne $economicRollbackTransitionCount) { throw "Expected $economicRollbackTransitionCount self-initializing failure increments, got $failureCounterOneCount" }
if ($regularRollbackCount -ne $economicRollbackTransitionCount) { throw "Expected $economicRollbackTransitionCount ordinary-production rollback branches, got $regularRollbackCount" }
if ($emergencyRollbackCount -ne $emergencyRollbackTransitionCount) { throw "Expected $emergencyRollbackTransitionCount ordinary-production emergency rollback branches, got $emergencyRollbackCount" }
if ($noRollbackKeepCount -ne $automationNoRollbackTransitionCount) { throw "Expected $automationNoRollbackTransitionCount automation no-rollback keep branches, got $noRollbackKeepCount" }
foreach ($transition in $retiredAutomationDownTransitions) {
    if ($selectorText.Contains("DOWN_CANDIDATE|$($transition.VarKey)|")) {
        throw "Retired automation downward candidate remains generated: $($transition.VarKey)"
    }
    if ($trialText.Contains("TRIAL_START|DOWN|$($transition.VarKey)|") -or $trialText.Contains("KEEP_NO_ROLLBACK|$($transition.VarKey)|")) {
        throw "Retired automation downward trial remains generated: $($transition.VarKey)"
    }
}
if ($capturedBandAssignmentCount -ne $capturedProductivityBandCount) { throw "Expected $capturedProductivityBandCount captured earnings bands, got $capturedBandAssignmentCount" }
if ($acceptanceBandBranchCount -ne $capturedProductivityBandCount) { throw "Expected $capturedProductivityBandCount earnings acceptance bands, got $acceptanceBandBranchCount" }

$coverage = [System.Text.StringBuilder]::new()
$coveredAutomationBuildings = @($activeTransitions | Where-Object Automation | Select-Object -ExpandProperty Building -Unique)
$coveredAutomationPmgs = @($activeTransitions | Where-Object Automation | Select-Object -ExpandProperty Pmg -Unique)
$newBuildingControlVariables = @($activeTransitions |
    Where-Object { -not $_.Automation -and $_.ExclusionGate } |
    Select-Object -ExpandProperty ExclusionGate -Unique)
$newBuildingsWithoutProductionControls = @($newBuildingCategories.Keys |
    Where-Object { $_ -notin $eligibleNewProductionBuildings })
$uncoveredAutomationBuildings = @($automationBuildings | Where-Object { $_ -notin $coveredAutomationBuildings } | Sort-Object)
$uncoveredAutomationPmgs = @($activeAutomationPmgs | Where-Object { $_ -notin $coveredAutomationPmgs } | Sort-Object)
[void]$coverage.AppendLine('# Generated Tech & Res automatic-production coverage')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine("- Generated active transitions: $($activeTransitions.Count)")
[void]$coverage.AppendLine("- Generation profile: $profileName")
[void]$coverage.AppendLine("- Permanent registry: $($registry.Rows.Count) transitions, $($registry.Buildings.Count) buildings, $(@($registry.Rows.GroupId | Sort-Object -Unique).Count) groups")
[void]$coverage.AppendLine("- Selected profile slots: $($transitions.Count) (other slots remain reserved)")
[void]$coverage.AppendLine("- Cleanup-only slots in this profile: $($registry.Rows.Count - $activeTransitions.Count)")
[void]$coverage.AppendLine("- Upward transitions: $(@($activeTransitions | Where-Object Direction -eq 'up').Count)")
[void]$coverage.AppendLine("- Downward transitions: $(@($activeTransitions | Where-Object Direction -eq 'down').Count) (ordinary production only)")
[void]$coverage.AppendLine("- Retired automation/transportation downward transition ID slots: $($retiredAutomationDownTransitions.Count)")
[void]$coverage.AppendLine("- Production buildings: $($productionBuildings.Count)")
[void]$coverage.AppendLine("- Ordinary-production economic rollback transitions: $economicRollbackTransitionCount")
[void]$coverage.AppendLine("- Active automation/transportation transitions without trial rollback: $automationNoRollbackTransitionCount/$(@($activeTransitions | Where-Object Automation).Count)")
[void]$coverage.AppendLine('- Active automation/transportation downward transitions: 0')
[void]$coverage.AppendLine("- Per-building production selectors: $($newBuildingControlVariables.Count)/$($eligibleNewProductionBuildings.Count) eligible Tech & Res new buildings")
[void]$coverage.AppendLine("- New buildings without an ordinary-production selector: $(if ($newBuildingsWithoutProductionControls.Count) { $newBuildingsWithoutProductionControls -join ', ' } else { 'none' })")
[void]$coverage.AppendLine("- Automation buildings covered: $($coveredAutomationBuildings.Count)/$($automationBuildings.Count)")
[void]$coverage.AppendLine("- Active automation PMGs covered: $($coveredAutomationPmgs.Count)/$($activeAutomationPmgs.Count)")
[void]$coverage.AppendLine("- Upstream automation building/PM pairs classified as automation or transport: $($upstreamAutomationBuildingPmPairs.Count - $missingUpstreamAutomationPairs.Count)/$($upstreamAutomationBuildingPmPairs.Count)")
[void]$coverage.AppendLine("- Explosives factory ordinary production transitions: $($explosivesProductionTransitions.Count) (up $(@($explosivesProductionTransitions | Where-Object Direction -eq 'up').Count), down $(@($explosivesProductionTransitions | Where-Object Direction -eq 'down').Count))")
[void]$coverage.AppendLine("- Earnings bands captured and accepted: $capturedProductivityBandCount/$acceptanceBandBranchCount (2% geometric bands; acceptance uses the captured band's lower boundary)")
[void]$coverage.AppendLine("- Uncovered automation buildings: $(if ($uncoveredAutomationBuildings.Count) { $uncoveredAutomationBuildings -join ', ' } else { 'none' })")
[void]$coverage.AppendLine("- Uncovered active automation PMGs: $(if ($uncoveredAutomationPmgs.Count) { $uncoveredAutomationPmgs -join ', ' } else { 'none' })")
[void]$coverage.AppendLine('- Intentionally excluded upstream orphan: `pmg_data_optimization_heavy_industry_software` (no effective building attachment).')
[void]$coverage.AppendLine('- Intentionally excluded upstream orphan: `pmg_train_automation_building_hydroponic` (its referenced attachment target does not exist).')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('## Resolved Tech & Res inputs')
[void]$coverage.AppendLine()
foreach ($path in $sourceMap.Sources.Keys) {
    [void]$coverage.AppendLine(('- `{0}` from `{1}`' -f $path, $sourceMap.Sources[$path]))
}
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('## Eligible transitions')
[void]$coverage.AppendLine()
[void]$coverage.AppendLine('| Building | PMG | Previous | Candidate | Direction | Kind | Trial rollback | Gate |')
[void]$coverage.AppendLine('|---|---|---|---|---|---|---|---|')
foreach ($transition in $activeTransitions | Sort-Object Building,Pmg,Previous,Candidate) {
    $kind = if ($transition.Automation) { if ($transition.Transport) { 'transport' } else { 'automation' } } else { 'production' }
    $rollback = if ($transition.RollbackEnabled) { 'enabled' } else { 'disabled' }
    $gate = if ($transition.ExclusionGate) { "$($transition.Gate) + NOT $($transition.ExclusionGate)" } else { $transition.Gate }
    [void]$coverage.AppendLine("| $($transition.Building) | $($transition.Pmg) | $($transition.Previous) | $($transition.Candidate) | $($transition.Direction) | $kind | $rollback | $gate |")
}
$coveragePath = Join-Path $OutputRoot 'TECHRES_AUTO_PM_COVERAGE.md'
# Validate the complete build before touching any of the four outputs.
foreach ($path in $effectsPath, $trialsPath, $triggersPath) {
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
}
[IO.File]::WriteAllText($effectsPath, $selectorText.Replace("`r`n", "`n"), [Text.UTF8Encoding]::new($true))
[IO.File]::WriteAllText($trialsPath, $trialText.Replace("`r`n", "`n"), [Text.UTF8Encoding]::new($true))
[IO.File]::WriteAllText($triggersPath, $triggerText.Replace("`r`n", "`n"), [Text.UTF8Encoding]::new($true))
[System.IO.File]::WriteAllText($coveragePath, $coverage.ToString().Replace("`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))

Write-Output "Generated $($activeTransitions.Count) active transitions ($($transitions.Count) profile slots)"
Write-Output "Production buildings: $($productionBuildings.Count)"
Write-Output "Automation buildings: $($automationBuildings.Count)"
Write-Output "Active automation PMGs: $($activeAutomationPmgs.Count)"
Write-Output $effectsPath
Write-Output $trialsPath
Write-Output $triggersPath
Write-Output $coveragePath
