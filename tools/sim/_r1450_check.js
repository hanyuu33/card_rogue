// node _r1450_check.js — independent R1446 audit, no training or file I/O
const trials = 50000, q = .066
const critical = {3:4.30265273, 8:2.36462425, 12:2.20098516, 14:2.16036866}
function simulate(k,n,delta,model,seed) {
  function u() {
    seed ^= seed << 13
    seed ^= seed >>> 17
    seed ^= seed << 5
    return ((seed >>> 0)+.5)/4294967296
  }
  const log = Math.log1p(-q)
  let hits = 0
  for (let i=0;i<trials;i++) {
    let sum=0, sq=0
    for (let j=0;j<k;j++) {
      // Skew null: 90% +2/3 pp, 10% -6 pp, mean 0, SD 2 pp.
      const effect = model==='skew' ? (u()<.1 ? -.06 : .02/3)
        : delta + model*Math.sqrt(-2*Math.log(u()))*Math.cos(2*Math.PI*u())
      const p = .5 + effect/(2*q)
      let net=0
      for (let a=-1; (a+=1+Math.floor(Math.log(u())/log))<n;)
        net += u()<p ? 1 : -1
      sum+=net
      sq+=net*net
    }
    const denom=k*sq-sum*sum
    if (denom>0 && sum>0 && sum*Math.sqrt((k-1)/denom)>critical[k]) hits++
  }
  const p=hits/trials, z=1.96, h=z*z/trials
  const mid=(p+h/2)/(1+h), r=z*Math.sqrt((p*(1-p)+h/4)/trials)/(1+h)
  return [p,mid-r,mid+r].map(x=>(100*x).toFixed(2)).join(' ')
}
let id=145000
for (const [k,n,tau] of [[3,480,0],[8,960,.02],[12,480,.02],[12,960,.02],
                         [12,720,.02],[14,480,.02],[12,960,'skew']])
  for (const d of tau==='skew' ? [0] : [0,.02])
    console.log([k,n,tau,d,simulate(k,n,d,tau,++id)].join(' '))
