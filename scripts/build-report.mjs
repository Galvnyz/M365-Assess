import fs from 'node:fs';
import path from 'node:path';
import { transformSync } from '@babel/core';

const assets = path.resolve('src/M365-Assess/assets');
const read = file => fs.readFileSync(path.join(assets, file), 'utf8').replace(/\r\n/g, '\n');
const sources = JSON.parse(read('report-sources.json'));
const candidate = 'report/candidate/';
const components = fs.readdirSync(path.join(assets, candidate)).sort().map(name => candidate + name);

// Explicit entry order around independent view modules. Each view registers with
// reportViews before Start.jsx mounts React. Keep the two renderers separate.
function ordered(files) {
  const specified = new Set(files);
  return files.flatMap(file => file.startsWith('*.')
    ? components.filter(name => name.endsWith(file.slice(1)) && !specified.has(name))
    : file);
}

function build(files, output) {
  const source = files.map(file => {
    const unit = read(file);
    if (unit.split('\n').length > 1000) throw new Error(`${file} exceeds 1,000 lines; split at a component boundary.`);
    return unit;
  }).join('\n');
  // Keep the checked-in bundle readable when the combined JSX passes Babel's 500 KB threshold.
  const { code } = transformSync(source, { filename: path.join(assets, output + '.jsx'), compact: false });
  const filename = output + '.js';
  fs.writeFileSync(path.join(assets, filename), code + '\n');
  const scripts = [filename, 'react.production.min.js', 'react-dom.production.min.js'];
  if (output === 'report-candidate') scripts.push('report-appearance.js');
  const size = scripts.reduce((n, f) => n + fs.statSync(path.join(assets, f)).size, 0);
  if (size > 2_500_000) console.warn(`${output} runtime exceeds 2.5 MB; review the generated HTML budget.`);
  if (size > 3_000_000) throw new Error(`${output} runtime exceeds 3 MB.`);
}

build(sources.legacy, 'report-app');
build(ordered(sources.candidate), 'report-candidate');
fs.writeFileSync(path.join(assets, 'report-candidate.css'), ordered(sources.styles).map(read).join('\n'));
