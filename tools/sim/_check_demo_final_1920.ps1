param([switch]$Run)
$ErrorActionPreference='Stop'
$hashes=@{
 '_smoke_demo_patch.py'='0687FA04A25EEAB6E025FCBBED44D42B9AB2AB011CBE6E4111B2E81BBD091A87'
 '_test_demo_process_1900.py'='2F802EEE3A96EFEACBD83D3EDF9A57746DFD198AD3ECD34D28A545EFAB034B79'
 '_verify_demo_landed.py'='E211DC3C12E2A14B56D84B5A3651B1766DC0E954F0C910D4480002EA05296964'
 '_probe_demo_intel_191x.py'='884E6470E5B5BD12EFF6AB282D56597F7F118497C543368D6416042F1DA1B9C2'
}
function Assert-DemoBytes {
 foreach($f in $hashes.Keys){if((Get-FileHash $f).Hash -ne $hashes[$f]){throw "drift $f"}}
}
function Assert-DemoLog($lines,$offline,$smoke){
 $cases='verify','verify_bad_empty','positive','empty_middle','empty_finite','missing_middle','missing_key','zero','negative','nan','empty_inf','macro_nan','no_trigger'
 $bad=0,0,0,0,0,2,2,1,3,2,2,2,0
 $labels=0,0,3,2,2,3,3,3,3,3,2,3,0
 if($lines.Count -ne 13){throw 'count'}
 for($i=0;$i -lt 15;$i++){
   $rc=[int]($i -eq 1 -or ($i -ge 5 -and $i -le 12))
   if($i -lt 13){
     $r=$lines[$i] | ConvertFrom-Json
     if($r.case -cne $cases[$i] -or $r.ok -isnot [bool] -or !$r.ok -or $r.rc -ne $rc -or $r.expected -ne $rc -or $r.stderr -match 'Traceback|SMOKE ERROR'){throw "case $i"}
     $s=$r.stdout
   }elseif($i -eq 13){$s=$offline}else{$s=$smoke}
   $summary=('总结：全部 PASS','总结：存在 FAIL')[$rc]
   if($i -eq 1){$summary+="，需复查"}
   if($s -match 'Traceback|SMOKE ERROR' -or !$s.TrimEnd().EndsWith($summary) -or [regex]::Matches($s,'总结：').Count -ne 1){throw "summary $i"}
   $fail=[regex]::Matches($s,'\[FAIL\]').Count
   $pass=[regex]::Matches($s,'\[PASS\]').Count
   if($i -lt 2 -or $i -eq 13){
     if($pass -ne 11-$rc -or $fail -ne $rc -or ($rc -and !$s.Contains('[FAIL] 无标签返回0'))){throw "offline $i"}
     continue
   }
   $b=[regex]::Matches($s,'(?m)^iter (\d+): .* finite=(True|False)\r?$')
   $t=[regex]::Matches($s,'总示范步采集=(\d+)，')
   if($b.Count -ne 3 -or $t.Count -ne 1 -or $fail -ne ($rc+[int]($i -eq 12)) -or $pass+$fail -ne 2){throw "counts $i"}
   $n=[int]$t[0].Groups[1].Value
   if(($i -eq 14 -and $n -le 0) -or ($i -lt 13 -and $n -ne $labels[$i])){throw "labels $i"}
   for($j=1;$j -le 3;$j++){
     $g=$b[$j-1].Groups
     if($g[1].Value -ne "$j" -or (($g[2].Value -eq 'False') -ne ($i -lt 13 -and $bad[$i] -eq $j))){throw "batch $i/$j"}
   }
 }
}
Assert-DemoBytes
if(!$Run){
 $l=Get-Content _demo_process_1900.jsonl -Encoding utf8
 $o=Get-Content _demo_offline_1900.log -Raw -Encoding utf8
 $s=Get-Content _demo_smoke_1900_i0.log -Raw -Encoding utf8
 Assert-DemoLog $l $o $s
 foreach($k in 1..6){
   $a=$l.Clone(); $b=$o; $c=$s
   switch($k){
     1 {$a[3]=$a[2]}
     2 {$a[5]=$a[5].Replace('loss=1 macro_loss=1 finite=True','loss=1 macro_loss=1 finite=False').Replace('loss=None macro_loss=1 finite=False','loss=None macro_loss=1 finite=True')}
     3 {$a[12]=$a[12].Replace('[FAIL]','[PASS]')}
     4 {$b=$o.Replace('[PASS]','[FAIL]')}
     5 {$c=$s.Replace('iter 2:', 'iter 1:')}
     6 {$c=$s -replace '采集=\d+','采集=0'}
   }
   try{Assert-DemoLog $a $b $c}catch{"REJECT $k $_";continue}
   throw "escaped $k"
 }
 'FIXTURE_ONLY_OK mutations=6/6'
 return
}
$d="runs/_demo_final_1920_$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $d | Select-Object -ExpandProperty FullName
$env:SIM_OBS_CTX='1'
$env:SIM_INTEL='1'
$env:PYTHONIOENCODING='utf-8'
function Invoke-DemoStep($log,$argv){
 $payload="import subprocess,sys; f=open('$d/$log','xb'); sys.exit(subprocess.call([sys.executable,'-B','-X','utf8',*sys.argv[1:]],stdout=f,stderr=subprocess.STDOUT))"
 python -B -X utf8 -c $payload @argv
 if($LASTEXITCODE -ne 0){throw "$log RC=$LASTEXITCODE"}
 "$log RC=0"
}
Invoke-DemoStep process.jsonl @('_test_demo_process_1900.py')
Invoke-DemoStep offline.log @('_verify_demo_landed.py')
$env:SIM_INTEL='0'
Invoke-DemoStep smoke.log @('-c',"import _smoke_demo_patch as m; m.CHECKPOINTS=m.Path('$d/checkpoints'); raise SystemExit(m.main())")
Assert-DemoBytes
Assert-DemoLog (Get-Content "$d/process.jsonl" -Encoding utf8) (Get-Content "$d/offline.log" -Raw -Encoding utf8) (Get-Content "$d/smoke.log" -Raw -Encoding utf8)
'FINAL_191X_OK cases=13 offline=11/0 intel0=3x6'
