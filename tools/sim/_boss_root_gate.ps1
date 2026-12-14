param([string]$Manifest, [switch]$History, [switch]$SelfTest)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if($Manifest){$Manifest=(Resolve-Path -LiteralPath $Manifest).Path}
if(($History -and $Manifest) -or ($SelfTest -and ($History -or $Manifest))){throw "choose one mode"}
function Read-JsonFile($file) {
    Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
}
function Get-T975([int]$df) {
    # Integrate cos(theta)^(df-1) from zero to atan(t/sqrt(df)).
    $lo=0.0; $hi=[math]::PI/2
    for($j=0;$j -lt 50;$j++){
        $x=($lo+$hi)/2
        $s=[math]::Sin($x); $c=[math]::Cos($x)
        if($df%2){$a=$x; $b=[math]::PI/2; $i=2}
        else {$a=$s; $b=1.0; $i=3}
        for(;$i -lt $df;$i+=2){
            $a=(($i-1)*$a+$s*[math]::Pow($c,$i-1))/$i
            $b=($i-1)*$b/$i
        }
        if($a/$b -lt 0.95){$lo=$x}else{$hi=$x}
    }
    [math]::Sqrt($df)*[math]::Tan($x)
}
function Get-RootTest($values){
    $k=$values.Count
    if($k -lt 12){return 'INELIGIBLE:k'}
    $mean=($values | Measure-Object -Average).Average
    $ss=0.0
    foreach($v in $values){$ss+=($v-$mean)*($v-$mean)}
    if(@($values | Sort-Object -Unique).Count -eq 1){return 'INELIGIBLE:variance'}
    $lower=$mean-(Get-T975 ($k-1))*[math]::Sqrt($ss/($k*($k-1)))
    "mean=$mean lower95=$lower pass=$($lower -gt 0)"
}
function Read-BossMap($dir,$file){
    $map=@{}
    foreach($g in (Read-JsonFile "$PSScriptRoot/runs/$dir/$file")){
        if($g.seed -isnot [int] -and $g.seed -isnot [long]){throw 'invalid seed'}
        $key=[string]$g.seed
        if($map.ContainsKey($key)){throw "duplicate $key"}
        if($g.rooms -isnot [pscustomobject]){throw 'invalid rooms'}
        $n=0
        if($g.rooms.PSObject.Properties['boss']){$n=$g.rooms.boss.n}
        if(($n -isnot [int] -and $n -isnot [long]) -or $n -lt 0){throw 'invalid boss count'}
        $map[$key]=[int]($n -gt 0)
    }
    $map
}
function Get-SeedOverlap($roots){
    $owner=@{}
    foreach($r in ($roots.Keys | Sort-Object)){
        foreach($id in $roots[$r].seen.Keys){
            if($owner.ContainsKey($id)){
                return "seed=$id roots=$($owner[$id]),$r"
            }
            $owner[$id]=$r
        }
    }
}
function Measure-Experiment($blocks,$file){
    $roots=@{}; $panels=@{}; $dirs=@{}
    $total=0; $left=0; $right=0
    foreach($p in $blocks){
        $r=[string]$p.root
        if(!$r.Trim() -or !([string]$p.panel).Trim()){throw 'missing ID'}
        foreach($dir in @($p.control,$p.mixed)){
            $path=(Resolve-Path -LiteralPath "$PSScriptRoot/runs/$dir/$file").Path
            if($dirs.ContainsKey($path)){throw "reused $path"}
            $dirs[$path]=1
        }
        $c=Read-BossMap $p.control $file
        $t=Read-BossMap $p.mixed $file
        if(!$roots.ContainsKey($r)){$roots[$r]=@{seen=@{}; delta=0; ids=@{}}}
        $row=$roots[$r]
        $row.ids.Add([string]$p.panel,1)
        $panels[[string]$p.panel]=1
        $keys=if($History -and $null -eq $p.seeds){$c.Keys}else{$p.seeds}
        if(!@($keys).Count -or $null -eq $keys){throw 'empty panel'}
        if($c.Count -ne @($keys).Count -or $t.Count -ne $c.Count){throw 'size mismatch'}
        foreach($key in $keys){
            $id=[string]$key
            if(!$c.ContainsKey($id) -or !$t.ContainsKey($id)){throw "unpaired $id"}
            $row.seen.Add($id,1)
            $d=$t[$id]-$c[$id]
            $row.delta+=$d; $total++
            if($d -lt 0){$left++}elseif($d -gt 0){$right++}
        }
    }
    $values=foreach($r in ($roots.Keys | Sort-Object)){
        $row=$roots[$r]
        Write-Host "$r $($row.delta)/$($row.seen.Count)"
        $row.delta/$row.seen.Count
    }
    "n=$total onlyC=$left onlyT=$right k=$($roots.Count) panels=$($panels.Count) $file"
    $overlap=Get-SeedOverlap $roots
    if($overlap){Write-Host "cross-root overlap $overlap"}
    if($file -ne 'eval_016.json' -or $total -lt 288 -or $panels.Count -lt 2){return 'INELIGIBLE:design'}
    if($roots.Count -lt 12){return 'INELIGIBLE:k'}
    if($overlap){return 'INELIGIBLE:seed_overlap'}
    Get-RootTest @($values)
}
function Get-GateExitCode([string]$verdict){
    if($verdict -cmatch '^mean=\S+ lower95=\S+ pass=True$'){return 0}
    if($verdict -cmatch '^mean=\S+ lower95=\S+ pass=False$'){return 2}
    if($verdict -cmatch '^INELIGIBLE:'){return 3}
    throw 'unknown gate verdict'
}
if($SelfTest){
    $sample=@{A=@{seen=@{'1'=1}}; B=@{seen=@{'2'=1}}}
    if(Get-SeedOverlap $sample){throw 'disjoint seeds'}
    $sample.B.seen.Add('1',1)
    if((Get-SeedOverlap $sample) -ne 'seed=1 roots=A,B' -or
       (Get-GateExitCode 'INELIGIBLE:seed_overlap') -ne 3){throw 'shared seed'}
    if([math]::Abs((Get-T975 11)-2.20098516) -gt 1e-7 -or [math]::Abs((Get-T975 12)-2.17881283) -gt 1e-7){throw 'quantile'}
    if((Get-RootTest (1..12)) -notmatch 'pass=True' -or (Get-RootTest (-6..5)) -notmatch 'pass=False' -or (Get-RootTest (1..11)) -ne 'INELIGIBLE:k'){throw 'gate'}
    if((Get-GateExitCode (Get-RootTest (1..12))) -ne 0 -or
       (Get-GateExitCode (Get-RootTest (-6..5))) -ne 2 -or
       (Get-GateExitCode (Get-RootTest (1..11))) -ne 3){throw 'exit code'}
    'PASS'; return
}
if(!$History){
    if(!$Manifest){throw 'supply -Manifest or -History or -SelfTest'}
    $lines=@(Measure-Experiment (Read-JsonFile $Manifest) 'eval_016.json')
    $lines
    exit (Get-GateExitCode $lines[-1])
}
$blocks=foreach($r in 121011,121012){
    foreach($e in 55000..55002){
        if($r -eq 121012 -and $e -ne 55000){continue}
        @{root=$r;panel=$e;control="deck_aux_C_s${r}_es$e";mixed="deck_aux_M_s${r}_es$e";seeds=$null}
    }
}
'deck_aux'; Measure-Experiment $blocks 'eval_016.json'
foreach($name in 'dose','pool'){
    $blocks=foreach($r in 121011,121012){
        foreach($p in (Read-JsonFile "$PSScriptRoot/runs/_${name}_manifest_s$r.json")){
            @{root=$r;panel=$p.name;control=$p.control;mixed=$p.mixed;seeds=$p.seeds}
        }
    }
    $name; Measure-Experiment $blocks 'eval_000.json'
}
foreach($spec in @('macro_a_v1',121021,55014,'update'),@('cogrowth_v1',121031,55018,'mixed')){
    $name,$start,$first,$arm=$spec
    $blocks=foreach($r in $start..($start+1)){
        foreach($e in $first..($first+2)){
            @{root=$r;panel=$e;control="$name/s${r}_control_es$e";mixed="$name/s${r}_${arm}_es$e";seeds=$null}
        }
    }
    $name; Measure-Experiment $blocks 'eval_000.json'
}
