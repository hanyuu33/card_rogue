param([int]$Expected=79)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
Set-Location $PSScriptRoot
function Read-TraceJson($path) {
    Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
}
function Get-StateKey($row) {
    if ($row.obs -notmatch '^[0-9a-f]{64}$') { throw 'obs' }
    "$($row.obs):$($row.hp):$($row.legal -join ',')"
}
$pilot='runs/hp0830_pilot_01'
$seen=@{}
$baseline=@{}
$rows=foreach ($dir in $pilot,'runs/hp0930_tail_01','runs/hp0950_preloss_01') {
    $before=$seen.Count
    foreach ($case in (Read-TraceJson "$dir/progress.json")) {
        $i=$case.index
        if ($dir -eq $pilot) {
            $baseline[$i]=$case
            $base=Read-TraceJson "$pilot/-1_${i}_0_0.json"
            if ($base.won -ne $false) { throw "baseline $i" }
            $case | Add-Member NoteProperty original $base.trace
        }
        $src=$baseline[$i]
        if ($src.seed -ne $case.seed -or $src.level -ne $case.level) { throw "identity $i" }
        $a=$src.original
        foreach ($k in $case.tested) {
            $id="$i@$k"
            $seen.Add($id,1)
            if ($seen.Count -gt 79) { throw 'budget' }
            $fork=Read-TraceJson "$dir/${k}_${i}_0_0.json"
            $b=$fork.trace
            $win=$id -eq '73@2'
            if ($fork.won -ne $win) { throw "outcome $id" }
            if ($win) {
                $repeat=Read-TraceJson "$dir/2_73_1_0.json"
                if (!$repeat.won -or (ConvertTo-Json $repeat.trace -Depth 8 -Compress) -cne (ConvertTo-Json $b -Depth 8 -Compress)) { throw 'repeat' }
            }
            $state=$null
            $policy=$null
            $n=[Math]::Min($a.Count,$b.Count)
            if ($n -le $k) { throw "short $id" }
            for ($j=0;$j -lt $n;$j++) {
                $x=$a[$j]
                $y=$b[$j]
                if ($null -eq $state -and (Get-StateKey $x) -cne (Get-StateKey $y)) { $state=$j }
                if ($null -eq $policy -and ($x.top1 -join ',') -cne ($y.top1 -join ',')) { $policy=$j }
                if ($j -lt $k -and $x.chosen -ne $y.chosen) { throw "prefix $id" }
            }
            $x=$a[$k]
            if (($null -ne $state -and $state -le $k) -or ($null -ne $policy -and $policy -le $k) -or
                $x.chosen -ne $x.first -or $x.first -eq $x.second -or $x.second -notin $x.legal -or
                $b[$k].chosen -ne $x.second) { throw "fork $id" }
            $kind=if ($null -ne $state) {'changed'} elseif ($a.Count -ne $b.Count -or $win) {'boundary'} else {'same'}
            [pscustomobject]@{id=$id;kind=$kind;state=$state;top1=$policy;level=$case.level;seed=$case.seed}
        }
    }
    "batch $dir $($seen.Count-$before)" | Write-Host
}
if ($rows.Count -ne $Expected -or $Expected -ne 79 -or ($rows | Where-Object id -NotLike '73@*').Count -ne 76) { throw 'count' }
$rows | Where-Object { $_.id -in '58@17','124@12','181@16','73@2' -or $_.kind -ne 'changed' } | Format-Table id,kind,state,top1
$same=@($rows | Where-Object kind -EQ same)
$hidden=@($rows | Where-Object { $_.kind -eq 'changed' -and $null -eq $_.top1 })
$boundary=@($rows | Where-Object kind -EQ boundary)
$gate=if (@($same | ForEach-Object seed | Sort-Object -Unique).Count -ge 3 -and @($same | ForEach-Object level | Sort-Object -Unique).Count -ge 2) {'REVIEW'} else {'STOP'}
"HP1000_STATE_OK 79 same $($same.Count) boundary $($boundary.Count) hidden $($hidden.Count) $gate"
