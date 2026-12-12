# Historical workflow IDs are save data. Existing rows, including retired
# down transitions, are immutable. New identities are reviewed as append-only rows.
function Import-AutoPmRegistry {
    param([string]$Path = (Join-Path $PSScriptRoot 'auto_pm_ids.csv'))

    $lines = [IO.File]::ReadAllLines($Path)
    $frozen = 2231
    if ($lines.Count -le $frozen) { throw 'Auto PM registry was truncated' }
    $prefix = ($lines[0..$frozen] -join "`n") + "`n"
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($prefix))).Replace('-', '')
    } finally { $sha.Dispose() }
    if ($hash -ne 'c22876ad62b71d479f0fe07230cabfbc3aefca1ae012e390bbb015af2a870436') {
        throw 'Released Auto PM identities changed. Restore the frozen rows and append new IDs.'
    }

    $buildings = @{}
    $groups = @{}
    $byBuilding = @{}
    $byEdge = @{}
    $owners = @{}
    $rows = @($lines | ConvertFrom-Csv)
    foreach ($row in $rows) {
        $edge = "$($row.Building)|$($row.Pmg)|$($row.Previous)|$($row.Candidate)|$($row.Direction)"
        $pair = "$($row.Building)|$($row.Pmg)"
        if ($row.Transition -cne ('t{0:D4}' -f ($byEdge.Count + 1)) -or $byEdge.ContainsKey($edge) -or
            $row.Workflow -cnotmatch '^b\d{3,}$' -or $row.GroupId -cnotmatch '^g\d{4,}$' -or
            $row.Direction -cnotin @('up','down') -or $row.Kind -cnotin @('production','automation','transport') -or
            $edge -cnotmatch '^building_[\w-]+\|pmg_[\w-]+\|pm_[\w-]+\|pm_[\w-]+\|(up|down)$') {
            throw "Invalid or duplicate auto PM identity: $edge"
        }
        if (($owners.ContainsKey($row.Workflow) -and $owners[$row.Workflow] -cne $row.Building) -or
            ($owners.ContainsKey($row.GroupId) -and $owners[$row.GroupId] -cne "$pair|$($row.Kind)") -or
            ($buildings.ContainsKey($row.Building) -and $buildings[$row.Building] -cne $row.Workflow) -or
            ($groups.ContainsKey($pair) -and $groups[$pair] -cne $row.GroupId)) {
            throw "Reassigned auto PM workflow or group: $edge"
        }
        $owners[$row.Workflow] = $row.Building
        $owners[$row.GroupId] = "$pair|$($row.Kind)"
        $buildings[$row.Building] = $row.Workflow
        $groups[$pair] = $row.GroupId
        $byEdge[$edge] = $row
        $byBuilding[$row.Building] += @($row)
    }
    [pscustomobject]@{ Buildings = $buildings; ByBuilding = $byBuilding; ByEdge = $byEdge; Rows = $rows }
}

function Set-AutoPmIdentities {
    param($Registry, $Transitions)

    $seen = @{}
    $priority = 0
    foreach ($t in $Transitions) {
        $edge = "$($t.Building)|$($t.Pmg)|$($t.Previous)|$($t.Candidate)|$($t.Direction)"
        $id = $Registry.ByEdge[$edge]
        $kind = if ($t.Transport) { 'transport' } elseif ($t.Automation) { 'automation' } else { 'production' }
        if (!$id) { throw "Unregistered auto PM transition. Append a reviewed ID before generation: $edge" }
        if ($seen.ContainsKey($edge) -or $kind -ne $id.Kind -or
            $t.CandidateEnabled -ne ($kind -eq 'production' -or $id.Direction -eq 'up') -or
            $t.RollbackEnabled -ne ($kind -eq 'production')) {
            throw "Duplicate or changed auto PM policy for $($id.Transition): $edge"
        }
        $seen[$edge] = $true
        # Selection priority is independent of the historical slot number.
        $t | Add-Member -NotePropertyMembers @{
            VarKey = $id.Transition
            WorkflowKey = $id.Workflow
            GroupKey = $id.GroupId
            Priority = $priority++
        }
    }
}
