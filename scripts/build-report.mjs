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

// An open report can't read the control files, so a list that the report shares with the collectors is
// built in: "../controls/consumer-mail-domains.json as consumerMail" becomes a constant of that name.
function data(entry) {
  const [file, name] = entry.split(' as ');
  const {description, ...value} = JSON.parse(read(file));
  return `const ${name} = ${JSON.stringify(value)};`;
}

function build(files, output) {
  const source = files.map(file => {
    if (file.includes(' as ')) return data(file);
    const unit = read(file);
    if (unit.split('\n').length > 700) throw new Error(`${file} exceeds 700 lines; split at a component boundary.`);
    return unit;
  }).join('\n');
  // Keep the checked-in bundle readable when the combined JSX passes Babel's 500 KB threshold.
  const { code } = transformSync(source, { filename: path.join(assets, output + '.jsx'), compact: false });
  fs.writeFileSync(path.join(assets, output + '.js'), code + '\n');
}

build(sources.legacy, 'report-app');
build(ordered(sources.candidate), 'report-candidate');
fs.writeFileSync(path.join(assets, 'report-candidate.css'), ordered(sources.styles).map(read).join('\n'));
