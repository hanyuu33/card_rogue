// R1445 independent audit. Run with node _r1445_check.js
// Geometric gaps sample discordant pairs. The critical value is the
// largest losing count with doubled exact binomial tail below .05.
let seed = 1445
function uniform() {
  seed ^= seed << 13
  seed ^= seed >>> 17
  seed ^= seed << 5
  return (seed >>> 0) / 4294967296
}
const critical = new Map()
function cutoff(n) {
  if (!critical.has(n)) {
    let term = 1n, sum = 1n, k = 0
    while (40n * sum < (1n << BigInt(n))) {
      term = term * BigInt(n-k) / BigInt(k+1)
      sum += term
      k++
    }
    critical.set(n, k-1)
  }
  return critical.get(n)
}
const trials = 50000
function rate(roots, total, q, tau, delta) {
  let pass = 0
  const log = Math.log1p(-q)
  for (let t = 0; t < trials; t++) {
    let b = 0, c = 0, pos = 0
    for (let j = 0; j < roots; j++) {
      const z = Math.sqrt(-2*Math.log(uniform())) * Math.cos(2*Math.PI*uniform())
      const p = .5 + (delta + tau*z)/(2*q)
      let net = 0, i = 0
      while ((i += 1 + Math.floor(Math.log(uniform()) / log)) <= total/roots) {
        if (uniform() < p) { b++; net++ }
        else { c++; net-- }
      }
      if (net > 0) pos++
    }
    if (pos >= 2 && b > c && c <= cutoff(b+c)) pass++
  }
  return (100*pass/trials).toFixed(2)
}
for (const [roots,total,q,tau] of [
  [3,1440,.066,0], [3,1440,.066,.02], [4,2880,.066,.02],
  [3,2304,.10,0], [3,3456,.04,0]
]) {
  console.log([roots,total,q,tau,...[0,.01,.02].map(d => rate(roots,total,q,tau,d))].join(' '))
}
