// -----------------------------------------------------------------------------
// Resumen Markdown de la suite de aceptación (Job Summary del job deploy) a partir del reporte JSON de Newman.
//
//   node tests/acceptance/summary.js tests/acceptance/reports/acceptance.json >> "$GITHUB_STEP_SUMMARY"
//
// Solo módulos de Node (fs): no necesita dependencias. Si el reporte no existe (Newman no llegó a correr),
// lo dice en el resumen en vez de fallar.
// -----------------------------------------------------------------------------
'use strict';
const fs = require('fs');

const file = process.argv[2] || 'tests/acceptance/reports/acceptance.json';
const esc = (s) => String(s).replace(/\|/g, '\|').replace(/\r?\n/g, ' ');

if (!fs.existsSync(file)) {
  console.log('## ❌ Pruebas de aceptación: no se generó el reporte (Newman no llegó a ejecutarse)\n');
  process.exit(0);
}

const report = JSON.parse(fs.readFileSync(file, 'utf8'));
const run = report.run;
const stats = run.stats;
const failed = stats.assertions.failed + stats.requests.failed + stats.testScripts.failed;
const env = Object.fromEntries((report.environment?.values || []).map((v) => [v.key, v.value]));

const out = [];
out.push(`## ${failed === 0 ? '✅' : '❌'} Pruebas de aceptación (Newman): ${failed === 0 ? 'APROBADAS' : 'FALLIDAS'}`);
out.push('');
out.push(`API: \`${env.baseUrl || '?'}\` · versión esperada \`${env.expectedVersion || '?'}\` · ` +
  `duración ${((run.timings.completed - run.timings.started) / 1000).toFixed(1)} s`);
out.push('');
out.push('| | Ejecutados | Fallidos |');
out.push('|---|---:|---:|');
out.push(`| Requests | ${stats.requests.total} | ${stats.requests.failed} |`);
out.push(`| Aserciones | ${stats.assertions.total} | ${stats.assertions.failed} |`);
out.push('');
out.push('| Resultado | Request | HTTP | Tiempo | Aserciones |');
out.push('|:---:|---|---:|---:|---:|');
for (const ex of run.executions) {
  const asserts = ex.assertions || [];
  const bad = asserts.filter((a) => a.error);
  const ok = !ex.requestError && bad.length === 0;
  const code = ex.response ? ex.response.code : (ex.requestError ? 'error' : '-');
  const time = ex.response ? `${ex.response.responseTime} ms` : '-';
  out.push(`| ${ok ? '✅' : '❌'} | ${esc(ex.item.name)} | ${code} | ${time} | ${asserts.length - bad.length}/${asserts.length} |`);
}
if (run.failures.length > 0) {
  out.push('');
  out.push('### Fallos');
  out.push('');
  for (const f of run.failures) {
    out.push(`- **${esc(f.source?.name || '?')}**: ${esc(f.error?.test || f.error?.name || '')} — ${esc(f.error?.message || '')}`);
  }
}
out.push('');
out.push('Reporte JUnit y JSON completos en el artefacto `reporte-aceptacion`.');
console.log(out.join('\n'));
