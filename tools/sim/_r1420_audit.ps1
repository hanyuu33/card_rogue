$ErrorActionPreference='Stop'
$manifest=Get-Content _exp1400_seeds.json -Raw | ConvertFrom-Json
if ($manifest.verdict.ok -ne $true) {throw 'seed manifest'}
$base='runs/_exp1400'
function Read-CoursePanel($dir,$stage,$start) {
    $rows=Get-Content "$dir/$stage.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    $sorted=@($rows | Sort-Object {[int]$_.seed})
    if ($sorted.Count -ne 96) { throw "$dir/$stage count" }
    for ($i=0;$i -lt 96;$i++) {
        if ($sorted[$i].seed -ne ($start+$i)) {throw "$dir/$stage seed"}
        if ($sorted[$i].layer -notin 2,3) {throw "$dir/$stage layer"}
    }
    return $sorted
}
foreach ($arm in 'NEW','OLD0') {
    try { $null=Read-CoursePanel "$base/_invalid_nol2_P1$arm" eval_000 150000; throw 'invalid accepted' }
    catch { if ($_.Exception.Message -notlike '* layer') {throw}; "Rejected $_" }
}
foreach ($p in 1..3) {
    $start=149000+1000*$p
    $data=@{}
    foreach ($arm in 'NEW','OLD0') {
        $dir="$base/P$p$arm"
        $cfg=Get-Content "$dir/config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
        if (!$cfg.l2_course -or !$cfg.strict_keys -or $cfg.seed -ne ($start+901) -or $cfg.eval_seed -ne $start) {throw "$dir config"}
        $null=Read-CoursePanel $dir eval_000 $start
        $data[$arm]=Read-CoursePanel $dir eval_016 $start
        $actual=foreach($i in 1..16){
            $batch=Get-Content ("$dir/train_{0:000}.json" -f $i) -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($batch.Count -ne 24 -or @($batch | Where-Object layer -notin 2,3).Count) {throw "$dir train layer/count $i"}
            $batch.seed
        }
        $root=[string]$cfg.seed
        if (Compare-Object $actual $manifest.seeds.$root.train) {throw "$dir training seeds"}
        $tr=@(Get-Content "$dir/metrics.jsonl" -Encoding UTF8 | ConvertFrom-Json | Where-Object name -like 'train_*')
        if ($tr.Count -ne 16) {throw "$dir train count"}
        for($i=1;$i -le 16;$i++){
            $t=$tr[$i-1]
            if ($t.name -ne ('train_{0:000}' -f $i) -or $t.battle_steps -ne 1024 -or $t.layer2 -ne 24 -or $t.runs -ne 24) {throw "$dir train $i"}
        }
    }
    $counts=@(0,0,0,0)
    for($i=0;$i -lt 96;$i++){
        $x=[int]($data.NEW[$i].rooms.boss.n -gt 0)
        $y=[int]($data.OLD0[$i].rooms.boss.n -gt 0)
        $counts[2*$x+$y]++
    }
    "P$p neither/old/new/both $counts"
}
