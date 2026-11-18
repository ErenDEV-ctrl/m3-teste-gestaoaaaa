const fs = require('node:fs');
const assert = require('node:assert/strict');
for (const file of ['index.html', 'public/index.html']) {
  const html = fs.readFileSync(file, 'utf8');
  const encoded = html.match(/const LEGACY_M3_B64\s*=\s*'([^']+)'/);
  assert.ok(encoded, `${file}: embedded application found`);
  const app = Buffer.from(encoded[1], 'base64').toString('utf8');
  assert.match(app, /Empresa contratante<select id="nc-empresa" required>[\s\S]*?value="Palmácea"[\s\S]*?value="Uniserve"/);
  assert.match(app, /const empresa=document\.getElementById\('nc-empresa'\)[\s\S]*?!\['Palmácea','Uniserve'\]\.includes\(empresa\)[\s\S]*?const c=\{id,numero,empresa,/);
  assert.match(app, /empresa:\['Palmácea','Uniserve'\]\.includes\(c\.empresa\)\?c\.empresa:null/);
  assert.match(app, /id:c\.id,numero:c\.numero,empresa:c\.empresa\|\|''/);
  assert.match(app, /Empresa não informada/);
}
const migration = fs.readFileSync('supabase/migrations/20261118195216_add_empresa_to_gdc_contratos.sql', 'utf8');
assert.match(migration, /add column if not exists empresa text/i);
assert.match(migration, /check \(empresa is null or empresa in \('Palmácea', 'Uniserve'\)\)/i);
console.log('OK: empresa contratante obrigatória, exibida e persistida em ambos os arquivos publicados.');
