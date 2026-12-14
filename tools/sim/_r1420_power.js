// Independent pairs. Sum over discordant count d, then both exact McNemar tails.
// Planning grid only. Omits negligible mass and excludes the panel direction rule.
function power(n, q, delta) {
    const p = (1 + delta / q) / 2;
    let mass = (1 - q) ** n;
    let total = 0;
    for (let d = 0; d <= n; d++) {
        if (mass > 1e-17) {
            let nullTerm = 0.5 ** d;
            let upper = p ** d;
            let lower = (1 - p) ** d;
            let tail = 0;
            for (let k = 0; k < d / 2; k++) {
                tail += nullTerm;
                if (2 * tail >= 0.05) break;
                total += mass * (upper + lower);
                const ratio = (d - k) / (k + 1);
                nullTerm *= ratio;
                upper *= ratio * (1 - p) / p;
                lower *= ratio * p / (1 - p);
            }
        }
        mass *= q / (1 - q) * (n - d) / (d + 1);
    }
    return total;
}

for (const q of [19 / 288, 0.1]) {
    for (const n of [288, 1440, 1728, 2304, 2592]) {
        if (power(n, q, 0) > 0.0500001) throw Error("size");
        console.log(q, n, ...[0.01, 0.02, 0.04].map(d => power(n, q, d)));
    }
}
