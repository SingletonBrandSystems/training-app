// Prints the app's exercise, block and plan data (from index.html) as JSON.
const fs = require('fs');
const html = fs.readFileSync(process.argv[2], 'utf8');
const a = html.indexOf('/* ---------- data ---------- */'), b = html.indexOf('/* ---------- helpers');
const src = html.slice(a, b) + ';return {EX,BL,PLAN};';
process.stdout.write(JSON.stringify(new Function(src)()));
